package io.github.minhtriet199.island_link

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.DisplayMetrics
import android.view.WindowManager
import org.json.JSONObject
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Asks Android for "Start now" (screen capture). Android shows this every time and no app can skip it.
 * Opened from the "PC wants to see your screen" notification or the Screen page; hands the answer to [LinkService].
 * If mouse control is off, it then offers to open Island Link's own Accessibility switch (no app may flip it itself).
 */
class ScreenShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) {
            startActivityForResult(getSystemService(MediaProjectionManager::class.java).createScreenCaptureIntent(), ASK)
        }
    }

    @Deprecated("the plain result API is enough for one question")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == ASK && resultCode == RESULT_OK && data != null) {
            startForegroundService(
                Intent(this, LinkService::class.java)
                    .setAction(LinkService.ACTION_SCREEN)
                    .putExtra(LinkService.EXTRA_CODE, resultCode)
                    .putExtra(LinkService.EXTRA_DATA, data)
            )
            if (!ControlService.isOn(this) && !neverAsk(this)) return askForControl()
        }
        finish()
    }

    private fun askForControl() {
        android.app.AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
            .setTitle(R.string.control_ask_title)
            .setMessage(R.string.control_ask_text)
            .setPositiveButton(R.string.control_ask_open) { _, _ -> openControlSwitch(this) }
            .setNegativeButton(R.string.control_ask_later, null)
            .setNeutralButton(R.string.control_ask_never) { _, _ ->
                getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean(NEVER, true).apply()
            }
            .setOnDismissListener { finish() }
            .show()
    }

    companion object {
        private const val ASK = 7
        private const val PREFS = "screen"
        private const val NEVER = "never-ask-control"

        private fun neverAsk(ctx: Context) = ctx.getSharedPreferences(PREFS, MODE_PRIVATE).getBoolean(NEVER, false)

        /** Island Link's own switch in Accessibility (Android 11+), or the whole list where that page doesn't exist. */
        fun openControlSwitch(ctx: Context) {
            val own = ComponentName(ctx, ControlService::class.java).flattenToString()
            val direct = Intent("android.settings.ACCESSIBILITY_DETAILS_SETTINGS")
                .putExtra(Intent.EXTRA_COMPONENT_NAME, own)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            val list = Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            runCatching { ctx.startActivity(direct) }.onFailure { runCatching { ctx.startActivity(list) } }
        }
    }
}

/**
 * The phone's screen as H.264 to the PC ("purpose":"screen", see island-link-pc screen.go). Android's permission
 * (the projection and its one mirror display) lives until [stop]; each time the PC watches is a session with its own
 * encoder and connection. Closing the PC window only ends the session ([pause]): the mirror gets no surface, nothing
 * is recorded or sent, and the next "Show phone screen" [resume]s without asking "Start now" again.
 * The PC's mouse and keys come back on the session connection and go to [ControlService].
 */
class ScreenStreamer(
    private val ctx: Context,
    private val projection: MediaProjection,
    private val pairing: Pairing,
    private val onEnd: () -> Unit,
) {
    @Volatile private var alive = true          // the projection: until stop()
    @Volatile private var session: Session? = null
    private var display: VirtualDisplay? = null // created once per projection (Android 14 allows only one)
    // Wi-Fi power saving delays packets by up to ~100 ms; Android's low-latency mode, only while a session runs
    private val wifiLock = (ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as android.net.wifi.WifiManager)
        .createWifiLock(
            if (android.os.Build.VERSION.SDK_INT >= 29) android.net.wifi.WifiManager.WIFI_MODE_FULL_LOW_LATENCY
            else @Suppress("DEPRECATION") android.net.wifi.WifiManager.WIFI_MODE_FULL_HIGH_PERF,
            "island-link-screen",
        ).apply { setReferenceCounted(false) }
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var toldAboutControl = false

    private val stopped = object : MediaProjection.Callback() {
        override fun onStop() = stop() // "Stop sharing" in Android's own UI
    }

    init {
        projection.registerCallback(stopped, main) // Android 14 wants this before the mirror
    }

    val watching get() = session != null

    /** The PC wants to watch: start a session (or, if one runs, give the new viewer a full picture). */
    fun resume() {
        if (!alive) return
        session?.let { it.keyframe(); return }
        val s = Session()
        session = s
        runCatching { wifiLock.acquire() }
        Thread({ s.run() }, "island-link-screen").start()
    }

    /** The PC stopped watching: end the session, keep the permission. */
    fun pause() {
        session?.end()
    }

    /** Ends everything (Stop in the notification, the PC shut down, or Android's own Stop sharing). */
    fun stop() {
        if (!alive) return
        alive = false
        session?.end()
        main.post {
            runCatching { display?.release() }
            runCatching { projection.unregisterCallback(stopped) }
            runCatching { projection.stop() }
            onEnd()
        }
    }

    fun keyframe() = session?.keyframe()

    private inner class Session {
        @Volatile private var running = true
        @Volatile private var codec: MediaCodec? = null
        @Volatile private var connection: Connection? = null

        fun keyframe() {
            runCatching { codec?.setParameters(Bundle().apply { putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0) }) }
        }

        fun end() {
            if (session === this) session = null // a new "Show phone screen" right away starts a fresh session
            if (!running) return
            running = false
            connection?.close()
        }

        fun run() {
            try {
                val c = Connection.open(pairing.host, pairing.port, pairing.fingerprint)
                connection = c
                if (!running) return
                c.send(JSONObject().put("t", "hello").put("id", pairing.id).put("key", pairing.key).put("purpose", "screen"))
                val reply = c.receive(HELLO_TIMEOUT_MS)
                if (reply?.optString("t") != "welcome") throw LinkError(reply?.optString("msg") ?: "The PC said no.")

                val (w, h, dpi) = captureSize()
                val enc = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
                codec = enc
                enc.configure(MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h).apply {
                    setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                    setInteger(MediaFormat.KEY_BIT_RATE, BITRATE)
                    setInteger(MediaFormat.KEY_FRAME_RATE, FPS)
                    setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 10) // the PC asks for key frames when it needs one
                    setLong(MediaFormat.KEY_REPEAT_PREVIOUS_FRAME_AFTER, 250_000) // a still screen keeps the link alive
                    setInteger(MediaFormat.KEY_PRIORITY, 0) // realtime
                }, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                val surface = enc.createInputSurface()
                enc.start()
                main.post {
                    if (!running) return@post
                    val d = display
                    if (d == null) {
                        display = projection.createVirtualDisplay(
                            "island-link", w, h, dpi, DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, surface, null, null
                        )
                    } else {
                        d.resize(w, h, dpi) // the phone may have turned since
                        d.surface = surface
                    }
                }
                Thread({ listen(c) }, "island-link-screen-input").start()

                val info = MediaCodec.BufferInfo()
                while (running) {
                    val i = enc.dequeueOutputBuffer(info, 200_000)
                    if (i < 0) continue
                    val buf = enc.getOutputBuffer(i)
                    if (buf != null && info.size > 0) {
                        val flags = when {
                            info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0 -> FRAME_CONFIG
                            info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0 -> FRAME_KEY
                            else -> 0
                        }
                        buf.position(info.offset)
                        buf.limit(info.offset + info.size)
                        c.sendFrame(flags, buf)
                    }
                    enc.releaseOutputBuffer(i, false)
                }
            } catch (_: Exception) {
                // the PC closed the viewer or went away: the session ends, the permission stays
            } finally {
                running = false
                connection?.close()
                ControlService.current?.lift() // never leave a finger down on the phone
                main.post {
                    runCatching { display?.surface = null } // the mirror draws nowhere until the next session
                    runCatching { codec?.stop() }
                    runCatching { codec?.release() }
                    codec = null
                }
                if (session === this) session = null
                if (session == null) runCatching { wifiLock.release() }
            }
        }

        /** The PC's mouse and keys: one JSON line each. */
        private fun listen(c: Connection) {
            while (running) {
                val m = try {
                    c.receive(0) ?: break
                } catch (_: Exception) {
                    break
                }
                if (m.optString("t") == "keyframe") {
                    keyframe()
                    continue
                }
                val control = ControlService.current
                if (control == null) {
                    if (!toldAboutControl) {
                        toldAboutControl = true
                        runCatching { c.sendFrame(FRAME_NOTE, JSONObject().put("t", "note").put("msg", ctx.getString(R.string.screen_control_off))) }
                    }
                    continue
                }
                control.handle(m)
            }
            end()
        }
    }

    /** The real screen scaled so its long side is at most [MAX_SIDE], in multiples of 16 for the encoder. */
    private fun captureSize(): Triple<Int, Int, Int> {
        val real = DisplayMetrics()
        @Suppress("DEPRECATION")
        ctx.getSystemService(WindowManager::class.java).defaultDisplay.getRealMetrics(real)
        val scale = minOf(1.0, MAX_SIDE.toDouble() / max(real.widthPixels, real.heightPixels))
        fun even16(v: Int) = max(16, (v * scale / 16).roundToInt() * 16)
        return Triple(even16(real.widthPixels), even16(real.heightPixels), real.densityDpi)
    }

    companion object {
        private const val HELLO_TIMEOUT_MS = 5_000
        private const val MAX_SIDE = 1600
        private const val BITRATE = 6_000_000
        private const val FPS = 60
        const val FRAME_CONFIG = 1
        const val FRAME_KEY = 2
        const val FRAME_NOTE = 0x80
    }
}

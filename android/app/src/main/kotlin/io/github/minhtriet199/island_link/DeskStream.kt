package io.github.minhtriet199.island_link

import android.content.Context
import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.view.TextureRegistry
import org.json.JSONObject
import java.io.DataInputStream

/**
 * The PC desktop on the Remote screen: H.264 from the PC's GPU ("purpose":"desk", see island-link-pc desktop.go),
 * decoded in hardware straight into a Flutter texture. Runs only while Remote is open.
 * Frames: 4-byte length, a flag byte (1 SPS/PPS, 2 key frame, 0x80 a JSON note), the data.
 */
class DeskStream(
    private val ctx: Context,
    private val texture: TextureRegistry.SurfaceProducer,
    private val what: String, // the screen to show, "" = the one in use on the PC
) {
    @Volatile private var running = true
    @Volatile private var connection: Connection? = null
    @Volatile private var codec: MediaCodec? = null

    val id: Long get() = texture.id()

    fun start() = Thread({ run() }, "island-link-desk").start()

    fun stop() {
        running = false
        connection?.close()
    }

    private fun run() {
        var ended: String? = null
        try {
            val pairing = Pairing.load(ctx) ?: throw LinkError("Not paired.")
            val c = Connection.open(pairing.host, pairing.port, pairing.fingerprint)
            connection = c
            if (!running) return
            c.send(JSONObject().put("t", "hello").put("id", pairing.id).put("key", pairing.key)
                .put("purpose", "desk").put("what", what))
            val reply = c.receive(HELLO_TIMEOUT_MS)
            if (reply?.optString("t") != "welcome") throw LinkError(reply?.optString("msg") ?: "The PC said no.")
            c.send(JSONObject().put("t", "go")) // the PC sends nothing before this, so no bytes sit in the line reader
            c.receiveTimeout(0)
            val input = DataInputStream(c.rawInput())
            var pts = 0L
            while (running) {
                val n = input.readInt()
                if (n < 1 || n > MAX_FRAME) throw LinkError("The PC sent a broken frame.")
                val flags = input.readUnsignedByte()
                val data = ByteArray(n - 1).also { input.readFully(it) }
                if (flags and FRAME_NOTE != 0) {
                    note(JSONObject(String(data, Charsets.UTF_8)))
                    continue
                }
                val dec = codec ?: continue
                val i = dec.dequeueInputBuffer(100_000)
                if (i < 0) continue // decoder busy: drop this unit, the next key frame repairs the picture
                dec.getInputBuffer(i)!!.apply { clear(); put(data) }
                val f = if (flags and FRAME_CONFIG != 0) MediaCodec.BUFFER_FLAG_CODEC_CONFIG else 0
                dec.queueInputBuffer(i, 0, data.size, pts, f)
                pts += 50_000 // 20 fps; only the order matters, frames are shown as they come
            }
        } catch (e: Exception) {
            if (running) ended = e.message ?: "The link to the PC dropped."
        } finally {
            running = false
            connection?.close()
            codec?.let { runCatching { it.stop() }; runCatching { it.release() } }
            codec = null
            val tex = id // before the release below
            Handler(Looper.getMainLooper()).post { texture.release() } // the Remote screen gets a new one next time
            LinkEvents.message(JSONObject().put("t", "desk").put("tex", tex).put("ended", true).put("msg", ended).toString())
        }
    }

    /** The PC's first frame: which screen, its size; the decoder starts here. Passed on to the Remote screen. */
    private fun note(n: JSONObject) {
        LinkEvents.message(n.put("tex", id).toString())
        val w = n.optInt("w"); val h = n.optInt("h")
        if (w <= 0 || h <= 0 || codec != null) return
        texture.setSize(w, h)
        val dec = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        dec.configure(MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h).apply {
            if (Build.VERSION.SDK_INT >= 30) setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            setInteger(MediaFormat.KEY_PRIORITY, 0) // realtime
        }, texture.surface, null, 0)
        dec.start()
        codec = dec
        Thread({ show(dec) }, "island-link-desk-out").start()
    }

    /** Shows every decoded frame at once (no clock: lowest delay). */
    private fun show(dec: MediaCodec) {
        val info = MediaCodec.BufferInfo()
        while (running && codec === dec) {
            val i = runCatching { dec.dequeueOutputBuffer(info, 100_000) }.getOrElse { return }
            if (i >= 0) runCatching { dec.releaseOutputBuffer(i, true) }
        }
    }

    companion object {
        private const val HELLO_TIMEOUT_MS = 5_000
        private const val MAX_FRAME = 8 shl 20
        private const val FRAME_CONFIG = 1
        private const val FRAME_NOTE = 0x80
    }
}

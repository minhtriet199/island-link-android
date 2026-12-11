package io.github.minhtriet199.island_link

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.media.projection.MediaProjectionManager
import android.net.ConnectivityManager
import android.net.Network
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import org.json.JSONObject
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.SocketTimeoutException
import java.util.concurrent.Executors

/** Link state the Flutter UI shows. */
enum class LinkStatus { UNPAIRED, CONNECTING, CONNECTED, OFFLINE }

/**
 * Keeps the one connection to the PC alive while the app is closed. Android requires a
 * foreground service (with its small permanent notification) for that. The Flutter UI is
 * not needed here, so its engine only runs while the app is open.
 */
class LinkService : Service() {
    @Volatile private var running = false
    @Volatile private var connection: Connection? = null
    private var worker: Thread? = null
    @Volatile private var sleeping = false
    @Volatile private var statusText: String? = null // a repeat start must not turn "Connected" back into "Looking"
    @Volatile private var down = false   // the last try failed: retries stay quiet in the notification
    @Volatile private var pcOff = false  // the PC said bye: wait for its knock instead of retrying often
    @Volatile private var knocks: DatagramSocket? = null
    @Volatile private var knockFrom: String? = null // a knock's sender: tried first, it may be the PC's new address
    @Volatile private var screen: ScreenStreamer? = null // sharing this phone's screen with the PC (ScreenShare.kt)
    private val files by lazy { FileSender(this) }
    private val downloads by lazy { DownloadNotifier(this) }
    private val outbox = Executors.newSingleThreadExecutor() // sockets can't be written on the UI thread
    private val watching = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
    @Volatile private var batteryLevel = -1
    @Volatile private var batteryCharging = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        current = this
        FitReminder.schedule(this)
        registerReceiver(batteryChanged, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        registerReceiver(unlocked, IntentFilter(Intent.ACTION_USER_PRESENT))
        getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(networkBack)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val pairing = Pairing.load(this)
        if (pairing == null) {
            publish(LinkStatus.UNPAIRED, null, null)
            stopSelf()
            return START_NOT_STICKY
        }
        startInForeground(notification(statusText ?: getString(R.string.link_connecting, pairing.pcName)))
        if (worker?.isAlive != true) {
            running = true
            // the knock socket first: the first try already sends a "where" from it
            if (knocks == null) knocks = runCatching { DatagramSocket(KNOCK_PORT) }.getOrNull()
            Thread({ listenForKnocks() }, "island-link-knock").apply { isDaemon = true; start() }
            worker = Thread({ loop(pairing) }, "island-link").apply { start() }
        } else {
            tryNow() // the app was opened: don't make the user wait out the backoff
        }
        when (intent?.action) {
            ACTION_SCREEN -> startScreen(pairing, intent)
            ACTION_SCREEN_STOP -> screen?.stop()
            ACTION_SCREEN_RESUME -> screen?.resume()
            FileSender.ACTION_SEND -> files.send(FileSender.urisOf(intent))
            ACTION_DO -> intent.getStringExtra(EXTRA_WHAT)?.let { send(JSONObject().put("t", "do").put("what", it)) }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        current = null
        unregisterReceiver(batteryChanged)
        unregisterReceiver(unlocked)
        knocks?.close()
        getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(networkBack)
        screen?.stop()
        connection?.close()
        worker?.interrupt()
        files.shutdown()
        outbox.shutdown()
        downloads.clear()
        if (Pairing.load(this) != null) publish(LinkStatus.OFFLINE, null, null)
        super.onDestroy()
    }

    /** Fitness log: hand the outbox to the PC and get its news (FitStore). No-op while offline: the next connect does it. */
    fun isConnected() = connection != null

    fun syncFit() {
        if (connection != null) send(FitStore.get(this).request())
    }

    /** Queues one message to the PC; false when there's no link right now. */
    fun send(msg: JSONObject): Boolean {
        if (msg.optString("t") == "watch") {
            if (msg.optBoolean("on")) watching.add(msg.optString("what")) else watching.remove(msg.optString("what"))
        }
        val c = connection ?: return false
        outbox.execute { runCatching { c.send(msg) } }
        return true
    }

    private val batteryChanged = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
            val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) * 100 / scale
            val charging = intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0
            if (level != batteryLevel || charging != batteryCharging) { // it fires far more often than this changes
                batteryLevel = level
                batteryCharging = charging
                sendBattery()
            }
        }
    }

    private fun sendBattery() {
        if (batteryLevel >= 0) send(JSONObject().put("t", "battery").put("level", batteryLevel).put("charging", batteryCharging))
    }

    /** Waiting between tries: try right away instead (timers also pause while the phone sleeps). */
    private fun tryNow() {
        if (sleeping) worker?.interrupt()
    }

    /** The network came back. */
    private val networkBack = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = tryNow()
    }

    /** The phone was unlocked: a cheap moment to check, the screen and Wi-Fi are on anyway. */
    private val unlocked = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = tryNow()
    }

    /**
     * The PC knocks (a small UDP packet) when it starts or wakes up, so the phone doesn't have to keep
     * asking. The PC may have moved (USB tethering, hotspot, another Wi-Fi), so a knock from any address
     * counts: it only starts the normal link, which checks the PC's fingerprint before anything is sent.
     */
    private fun listenForKnocks() {
        val socket = knocks ?: return
        val buf = ByteArray(64)
        while (running) {
            val packet = DatagramPacket(buf, buf.size)
            if (runCatching { socket.receive(packet) }.isFailure) return // closed in onDestroy
            if (!String(packet.data, 0, packet.length).contains("\"knock\"")) continue // e.g. our own "where" echoed back
            val from = packet.address?.hostAddress ?: continue
            knockFrom = from
            pcOff = false
            tryNow()
        }
    }

    /**
     * Asks "where is the PC?" with a broadcast on this network: the helper answers with a knock on
     * [KNOCK_PORT], and the knock's sender is tried next. Finds the PC after it or this phone got a new
     * address. Only on a fresh try (app opened, Try again, Wi-Fi joined, unlocked, link just dropped), never
     * on a timer. Its own socket and thread: the knock socket's setters wait for its blocked receive(), which
     * once froze every message to the PC.
     */
    private fun askWhere() {
        if (knocks == null) return // nobody would hear the answer
        Thread({
            runCatching {
                DatagramSocket().use { s ->
                    s.broadcast = true
                    val data = "{\"t\":\"where\"}\n".toByteArray()
                    s.send(DatagramPacket(data, data.size, InetAddress.getByName("255.255.255.255"), KNOCK_PORT))
                }
            }
        }, "island-link-where").apply { isDaemon = true; start() }
    }

    /** Connect, say hello, listen; on any drop wait a bit longer each time and retry. */
    private fun loop(paired: Pairing) {
        var pairing = paired
        var backoffMs = 1_000L
        while (running) {
            publish(LinkStatus.CONNECTING, pairing.pcName, null)
            if (backoffMs == 1_000L) askWhere()
            try {
                val (host, conn) = openAny(pairing)
                if (host != pairing.host) { // the PC moved: the next try, files and screen sharing go there
                    pairing = pairing.copy(host = host, oldHost = pairing.host)
                    pairing.save(this)
                }
                conn.use { c ->
                    c.send(JSONObject().put("t", "hello").put("id", pairing.id).put("key", pairing.key))
                    val reply = c.receive(HELLO_TIMEOUT_MS) ?: throw LinkError("The PC closed the connection.")
                    if (reply.optString("t") != "welcome") {
                        if (reply.optString("msg") == "unpaired") return forgotten()
                        throw LinkError(reply.optString("msg", "The PC said no."))
                    }
                    connection = c // only now: nothing else may reach the PC before the hello
                    LinkEvents.terminal = reply.optBoolean("terminal")
                    down = false
                    pcOff = false
                    publish(LinkStatus.CONNECTED, reply.optString("pc", pairing.pcName), null)
                    backoffMs = 1_000L
                    sendBattery()
                    watching.forEach { send(JSONObject().put("t", "watch").put("what", it).put("on", true)) }
                    FitStore.get(this).connected()
                    syncFit() // every connect: after a night away, the PC and phone catch up both ways
                    talk(c)
                }
                if (!running) return
                down = true
                publish(LinkStatus.OFFLINE, pairing.pcName, null)
            } catch (e: Exception) {
                if (!running) return
                down = true
                publish(LinkStatus.OFFLINE, pairing.pcName, e.message)
            } finally {
                connection = null
            }
            // the PC said bye: it knocks when it's back, so only check now and then (unlock / Wi-Fi also try)
            val wait = if (pcOff) MAX_BACKOFF_MS else backoffMs
            try {
                sleeping = true
                Thread.sleep(wait)
                backoffMs = (backoffMs * 2).coerceAtMost(MAX_BACKOFF_MS)
            } catch (_: InterruptedException) {
                if (!running) return
                backoffMs = 1_000L // something changed (knock, Wi-Fi, unlock, app opened): start fresh
            } finally {
                sleeping = false
            }
        }
    }

    /**
     * Opens the link at the first address that answers with the paired PC's fingerprint: a knock's
     * sender, then where it answered last, then the address before (back on the old network).
     */
    private fun openAny(pairing: Pairing): Pair<String, Connection> {
        val hosts = listOfNotNull(knockFrom, pairing.host, pairing.oldHost).filter { it.isNotEmpty() }.distinct()
        knockFrom = null
        var error: Exception? = null
        for (h in hosts) {
            try {
                return h to Connection.open(h, pairing.port, pairing.fingerprint)
            } catch (e: Exception) {
                if (error == null || h == pairing.host) error = e // show the usual address's error, not a stray knock's
            }
        }
        throw error ?: LinkError("No address to try.")
    }

    /**
     * Read until the link drops. The PC pings every 30 s: its packet wakes this phone from deep sleep, where
     * a timer here wouldn't fire. Hearing nothing for [DEAD_AFTER_MS] means the link is gone.
     */
    private fun talk(c: Connection) {
        while (running) {
            val msg = try {
                c.receive(DEAD_AFTER_MS) ?: return
            } catch (_: SocketTimeoutException) {
                return
            }
            when (msg.optString("t")) {
                "ping" -> send(JSONObject().put("t", "pong"))
                "bye" -> { pcOff = true; screen?.stop(); return } // the PC shut down: sharing ends for good
                "screen" -> if (msg.optBoolean("on")) askForScreen() else screen?.stop()
                "update" -> offerUpdate(msg.optString("name"))
                "pong" -> Unit
                "fit" -> {
                    if (FitStore.get(this).receive(msg)) syncFit()
                    LinkEvents.message("""{"t":"fit"}""") // the open screen re-reads the store
                }
                "error" -> if (msg.optString("msg") == "unpaired") return forgotten()
                "dl" -> {
                    LinkEvents.lastDownload = msg.toString()
                    LinkEvents.message(msg.toString())
                    downloads.update(msg.getJSONObject("s"))
                }
                "config" -> {
                    LinkEvents.terminal = msg.optBoolean("terminal")
                    LinkEvents.message(msg.toString())
                }
                else -> LinkEvents.message(msg.toString())
            }
        }
    }

    /**
     * The PC wants to show this phone's screen. Android only allows capture after "Start now" on the phone, and an app
     * in the background can't open that by itself, so a notification asks for the tap.
     */
    private fun askForScreen() {
        val asleepOrLocked = !getSystemService(android.os.PowerManager::class.java).isInteractive ||
            getSystemService(android.app.KeyguardManager::class.java).isKeyguardLocked
        val s = screen
        // with the Accessibility switch on, Android lets this app come forward by itself: wake + unlock only
        if (ControlService.current != null && (s == null || asleepOrLocked)) {
            startActivity(Intent(this, WakeActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra(WakeActivity.EXTRA_ASK, s == null))
            return
        }
        if (s != null) return s.resume() // the permission is still there: no "Start now" needed
        val nm = getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(SCREEN_CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(SCREEN_CHANNEL, getString(R.string.screen_channel), NotificationManager.IMPORTANCE_HIGH)
            )
        }
        val open = PendingIntent.getActivity(
            this, 1, Intent(this, ScreenShareActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE,
        )
        nm.notify(SCREEN_NOTIFICATION_ID, Notification.Builder(this, SCREEN_CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_leaf)
            .setContentTitle(getString(R.string.screen_ask_title, Pairing.load(this)?.pcName ?: "PC"))
            .setContentText(getString(R.string.screen_ask_text))
            .setContentIntent(open)
            .setAutoCancel(true)
            .setTimeoutAfter(SCREEN_ASK_MS)
            .build())
    }

    /** The PC has a new version of this app (island-link-pc update-phone): one tap starts UpdateActivity. */
    private fun offerUpdate(name: String) {
        val nm = getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(SCREEN_CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(SCREEN_CHANNEL, getString(R.string.screen_channel), NotificationManager.IMPORTANCE_HIGH)
            )
        }
        val open = PendingIntent.getActivity(
            this, 3, Intent(this, UpdateActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE,
        )
        nm.notify(UPDATE_NOTIFICATION_ID, Notification.Builder(this, SCREEN_CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_leaf)
            .setContentTitle(getString(R.string.update_ready))
            .setContentText(getString(R.string.update_tap, name))
            .setContentIntent(open)
            .setAutoCancel(true)
            .build())
    }

    /** "Start now" was tapped: capture needs the media-projection kind of foreground service first (Android 14). */
    private fun startScreen(pairing: Pairing, intent: Intent) {
        getSystemService(NotificationManager::class.java).cancel(SCREEN_NOTIFICATION_ID)
        screen?.stop()
        val data: Intent = (if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(EXTRA_DATA, Intent::class.java)
            else @Suppress("DEPRECATION") intent.getParcelableExtra(EXTRA_DATA)) ?: return
        val sharing = getString(R.string.screen_sharing, pairing.pcName)
        startInForeground(notification(sharing, withStop = true), withScreen = true)
        val projection = runCatching {
            getSystemService(MediaProjectionManager::class.java).getMediaProjection(intent.getIntExtra(EXTRA_CODE, 0), data)
        }.getOrNull()
        if (projection == null) {
            startInForeground(notification(statusText ?: sharing), withScreen = false)
            return
        }
        lateinit var mine: ScreenStreamer
        mine = ScreenStreamer(this, projection, pairing) {
            if (screen !== mine) return@ScreenStreamer // an older share ending after a newer one started
            screen = null
            if (running) startInForeground(notification(statusText ?: ""), withScreen = false)
        }
        screen = mine
        mine.resume()
    }

    /** The PC no longer knows this phone (it was removed there): drop the pairing. */
    private fun forgotten() {
        Pairing.clear(this)
        running = false
        publish(LinkStatus.UNPAIRED, null, getString(R.string.link_forgotten))
        stopSelf()
    }

    private fun publish(status: LinkStatus, pc: String?, error: String?) {
        LinkEvents.post(status, pc, error)
        if (status == LinkStatus.UNPAIRED || !running) return
        if (status == LinkStatus.CONNECTING && down) return // retries keep the "can't reach" line instead of flickering
        val text = when (status) {
            LinkStatus.CONNECTED -> getString(R.string.link_connected, pc)
            LinkStatus.CONNECTING -> getString(R.string.link_connecting, pc)
            else -> getString(if (pcOff) R.string.link_pc_off else R.string.link_offline, pc)
        }
        if (text == statusText) return
        statusText = text
        if (screen != null) return // "Sharing your screen" + Stop stays up until the share ends
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, notification(text))
    }

    private fun startInForeground(n: Notification, withScreen: Boolean = screen != null) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val type = ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE or
                (if (withScreen) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION else 0)
            startForeground(NOTIFICATION_ID, n, type)
        } else {
            startForeground(NOTIFICATION_ID, n)
        }
    }

    private fun notification(text: String, withStop: Boolean = false): Notification {
        val nm = getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, getString(R.string.link_channel), NotificationManager.IMPORTANCE_MIN)
            )
        }
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE
        )
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_leaf)
            .setContentTitle(getString(R.string.app_name))
            .setContentText(text)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .apply {
                if (withStop) addAction(Notification.Action.Builder(null, getString(R.string.screen_stop),
                    PendingIntent.getService(this@LinkService, 2,
                        Intent(this@LinkService, LinkService::class.java).setAction(ACTION_SCREEN_STOP),
                        PendingIntent.FLAG_IMMUTABLE)).build())
            }
            .build()
    }

    companion object {
        private const val CHANNEL = "link"
        private const val NOTIFICATION_ID = 1
        private const val HELLO_TIMEOUT_MS = 5_000
        private const val DEAD_AFTER_MS = 70_000
        private const val MAX_BACKOFF_MS = 15 * 60_000L // rare on its own: knocks, unlock and Wi-Fi bring it back sooner
        private const val KNOCK_PORT = 47801 // the PC's wake.go knocks here

        private const val SCREEN_CHANNEL = "screen"
        private const val SCREEN_NOTIFICATION_ID = 4
        private const val UPDATE_NOTIFICATION_ID = 5
        private const val SCREEN_ASK_MS = 60_000L
        const val ACTION_SCREEN = "io.github.minhtriet199.island_link.SCREEN"
        const val ACTION_SCREEN_STOP = "io.github.minhtriet199.island_link.SCREEN_STOP"
        const val ACTION_SCREEN_RESUME = "io.github.minhtriet199.island_link.SCREEN_RESUME"
        const val EXTRA_CODE = "code"
        const val EXTRA_DATA = "data"
        const val ACTION_DO = "io.github.minhtriet199.island_link.DO"
        const val EXTRA_WHAT = "what"

        /** The running service, for the notification listener and the UI. */
        @Volatile var current: LinkService? = null
            private set

        fun start(ctx: Context) = ctx.startForegroundService(Intent(ctx, LinkService::class.java))
        fun stop(ctx: Context) = ctx.stopService(Intent(ctx, LinkService::class.java))
    }
}

/** Last known link state, pushed to whoever listens (the Flutter UI while it's open). */
object LinkEvents {
    private val main = Handler(Looper.getMainLooper())
    @Volatile var last: Map<String, Any?> = mapOf("status" to LinkStatus.UNPAIRED.name.lowercase())
        private set
    var listener: ((Map<String, Any?>) -> Unit)? = null
    var messages: ((String) -> Unit)? = null
    @Volatile var lastDownload: String? = null
    @Volatile var terminal = false

    /** A message from the PC for the open Flutter screen, as JSON text. */
    fun message(json: String) {
        main.post { messages?.invoke(json) }
    }

    fun post(status: LinkStatus, pc: String?, error: String?) {
        val event = mapOf("status" to status.name.lowercase(), "pc" to pc, "error" to error)
        last = event
        main.post { listener?.invoke(event) }
    }
}

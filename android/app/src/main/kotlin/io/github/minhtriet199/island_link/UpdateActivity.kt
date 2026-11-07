package io.github.minhtriet199.island_link

import android.app.Activity
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import android.os.Bundle
import android.widget.Toast
import org.json.JSONObject
import java.io.DataInputStream
import kotlin.concurrent.thread

/**
 * Installs a new Island Link that the PC offers (island-link-pc update-phone), so updates need no adb or
 * Developer options. Opened from the "New Island Link ready" notification. Android's installer checks the
 * signature and shows its own Install button; the first time it also asks to allow installs from Island Link.
 */
class UpdateActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent.action == ACTION_STATUS) return onStatus(intent)
        if (savedInstanceState != null) return
        val pairing = Pairing.load(this) ?: return finish()
        Toast.makeText(this, getString(R.string.update_getting), Toast.LENGTH_SHORT).show()
        thread(name = "island-link-update") {
            try {
                install(pairing)
            } catch (e: Exception) {
                runOnUiThread {
                    Toast.makeText(this, getString(R.string.update_failed, e.message ?: ""), Toast.LENGTH_LONG).show()
                    finish()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == ACTION_STATUS) onStatus(intent)
    }

    private fun install(pairing: Pairing) {
        val installer = packageManager.packageInstaller
        Connection.open(pairing.host, pairing.port, pairing.fingerprint).use { c ->
            c.send(JSONObject().put("t", "hello").put("id", pairing.id).put("key", pairing.key).put("purpose", "apk"))
            val reply = c.receive(HELLO_TIMEOUT_MS)
            if (reply?.optString("t") != "welcome") throw LinkError(reply?.optString("msg") ?: "The PC said no.")
            c.send(JSONObject().put("t", "get")) // the PC sends nothing before this, so no bytes sit in the line reader
            c.receiveTimeout(TRANSFER_TIMEOUT_MS)
            val input = DataInputStream(c.rawInput())
            val size = input.readLong()
            if (size <= 0 || size > MAX_APK) throw LinkError("The PC sent no app.")
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
                setAppPackageName(packageName)
                setSize(size)
                if (Build.VERSION.SDK_INT >= 31) setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
            }
            val id = installer.createSession(params)
            installer.openSession(id).use { session ->
                session.openWrite("island-link.apk", 0, size).use { out ->
                    val buf = ByteArray(64 * 1024)
                    var left = size
                    while (left > 0) {
                        val n = input.read(buf, 0, minOf(buf.size.toLong(), left).toInt())
                        if (n < 0) throw LinkError("The app arrived cut off.")
                        out.write(buf, 0, n)
                        left -= n
                    }
                    session.fsync(out)
                }
                val status = PendingIntent.getActivity(
                    this, 0, Intent(this, UpdateActivity::class.java).setAction(ACTION_STATUS),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE, // the installer fills in the result
                )
                session.commit(status.intentSender)
            }
        }
    }

    private fun onStatus(intent: Intent) {
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirm: Intent? = if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                    else @Suppress("DEPRECATION") intent.getParcelableExtra(Intent.EXTRA_INTENT)
                confirm?.let { startActivity(it) } // Android's own "Install?" (and, once, "allow from this app")
            }
            PackageInstaller.STATUS_SUCCESS -> Unit // the app restarts as the new version
            else -> Toast.makeText(
                this, getString(R.string.update_failed, intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: ""),
                Toast.LENGTH_LONG,
            ).show()
        }
        finish()
    }

    companion object {
        private const val ACTION_STATUS = "io.github.minhtriet199.island_link.UPDATE_STATUS"
        private const val HELLO_TIMEOUT_MS = 5_000
        private const val TRANSFER_TIMEOUT_MS = 60_000
        private const val MAX_APK = 512L shl 20
    }
}

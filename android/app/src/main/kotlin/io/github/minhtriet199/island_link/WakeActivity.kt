package io.github.minhtriet199.island_link

import android.app.Activity
import android.app.KeyguardManager
import android.content.Intent
import android.os.Bundle

/**
 * "Show phone screen" while the phone is asleep or locked: turns the screen on and shows Android's own unlock
 * (PIN / fingerprint / face). Once unlocked it goes on: to "Start now" the first time ([EXTRA_ASK]), otherwise
 * straight to sharing. Started by [LinkService] without a tap, which Android allows because Island Link's
 * Accessibility switch (mouse control) is on; without it the notification is used instead.
 */
class WakeActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setShowWhenLocked(true)
        setTurnScreenOn(true)
        val ask = intent.getBooleanExtra(EXTRA_ASK, false)
        val keyguard = getSystemService(KeyguardManager::class.java)
        if (!keyguard.isKeyguardLocked) return next(ask)
        keyguard.requestDismissKeyguard(this, object : KeyguardManager.KeyguardDismissCallback() {
            override fun onDismissSucceeded() = next(ask)
            override fun onDismissCancelled() = finish()
            override fun onDismissError() = finish()
        })
    }

    private fun next(ask: Boolean) {
        if (ask) {
            startActivity(Intent(this, ScreenShareActivity::class.java))
        } else {
            startService(Intent(this, LinkService::class.java).setAction(LinkService.ACTION_SCREEN_RESUME))
        }
        finish()
    }

    companion object {
        const val EXTRA_ASK = "ask"
    }
}

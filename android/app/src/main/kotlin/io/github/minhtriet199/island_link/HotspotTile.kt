package io.github.minhtriet199.island_link

import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.service.quicksettings.TileService

/**
 * Android only lets its own system apps switch the hotspot or USB tethering on, so Island Link opens
 * Android's "Hotspot & tethering" page instead: from the Hotspot app icon or this Quick Settings tile.
 */
object Hotspot {
    fun intent(): Intent = Intent("android.settings.TETHER_SETTINGS").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    fun open(ctx: Context) {
        try {
            ctx.startActivity(intent())
        } catch (_: ActivityNotFoundException) { // a phone without that page: the network settings are close by
            ctx.startActivity(Intent(Settings.ACTION_WIRELESS_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }
}

class HotspotTile : TileService() {
    override fun onClick() {
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(
                PendingIntent.getActivity(this, 0, Hotspot.intent(), PendingIntent.FLAG_IMMUTABLE),
            )
        } else {
            @Suppress("DEPRECATION", "StartActivityAndCollapseDeprecated") // the PendingIntent form needs API 34
            startActivityAndCollapse(Hotspot.intent())
        }
    }
}

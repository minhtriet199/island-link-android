package io.github.minhtriet199.island_link

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalTime
import kotlin.random.Random

/**
 * Water reminder, set in plan.json: "remind": {"water": 90, "from": "08:00", "to": "22:00"} (water 0 = off).
 * An inexact alarm checks every 30 min (no exact-alarm permission, little battery): inside the hours, under the day's
 * goal and nothing drunk for `water` minutes → a notification whose "+250 ml" logs it right there and syncs.
 */
class FitReminder : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        when (intent.action) {
            ACTION_WATER -> {
                FitStore.get(ctx).add(waterEntry())
                LinkService.current?.syncFit()
                ctx.getSystemService(NotificationManager::class.java).cancel(ID)
            }
            else -> check(ctx)
        }
        schedule(ctx)
    }

    private fun check(ctx: Context) {
        val store = FitStore.get(ctx)
        val plan = store.plan()
        val remind = plan.optJSONObject("remind") ?: JSONObject()
        val every = remind.optInt("water", 90)
        val now = LocalTime.now()
        if (every <= 0 || now < time(remind.optString("from"), 8) || now > time(remind.optString("to"), 22)) return
        val (drunk, lastAt) = store.waterToday()
        val goal = plan.optInt("waterMl", 2500)
        val since = lastAt ?: time(remind.optString("from"), 8)
        if (drunk >= goal || java.time.Duration.between(since, now).toMinutes() < every) return
        val nm = ctx.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "Reminders", NotificationManager.IMPORTANCE_DEFAULT))
        val add = PendingIntent.getBroadcast(ctx, 1, Intent(ctx, FitReminder::class.java).setAction(ACTION_WATER), PendingIntent.FLAG_IMMUTABLE)
        val open = PendingIntent.getActivity(ctx, 0, Intent(ctx, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        nm.notify(ID, Notification.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_leaf)
            .setContentTitle("Time for some water 💧")
            .setContentText("$drunk / $goal ml today")
            .setContentIntent(open)
            .setAutoCancel(true)
            .addAction(Notification.Action.Builder(null, "+250 ml", add).build())
            .build())
    }

    companion object {
        private const val CHANNEL = "fit_reminders"
        private const val ID = 4201
        private const val ACTION_CHECK = "io.github.minhtriet199.island_link.FIT_CHECK"
        private const val ACTION_WATER = "io.github.minhtriet199.island_link.FIT_WATER"
        private const val CHECK_MS = 30 * 60 * 1000L

        /** The next check in about 30 min (called on boot, link start and after every check). */
        fun schedule(ctx: Context) {
            val pi = PendingIntent.getBroadcast(ctx, 0, Intent(ctx, FitReminder::class.java).setAction(ACTION_CHECK), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            ctx.getSystemService(AlarmManager::class.java).setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME, android.os.SystemClock.elapsedRealtime() + CHECK_MS, pi)
        }

        private fun time(s: String, fallbackHour: Int): LocalTime = runCatching { LocalTime.parse(s) }.getOrElse { LocalTime.of(fallbackHour, 0) }

        private fun waterEntry(): String {
            val now = System.currentTimeMillis()
            val t = LocalTime.now()
            return JSONObject().put("id", "ph${now.toString(16)}${Random.nextInt(1 shl 16).toString(16)}").put("mod", now)
                .put("day", LocalDate.now().toString()).put("time", "%02d:%02d".format(t.hour, t.minute))
                .put("k", "water").put("val", 250).toString()
        }
    }
}

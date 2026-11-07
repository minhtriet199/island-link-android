package io.github.minhtriet199.island_link

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Path
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.DisplayMetrics
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import org.json.JSONObject

/**
 * Lets the PC tap, swipe and type while it shows this phone's screen. Only does something when the PC sends input
 * during a screen share the owner started on the phone; it reads nothing from other apps. Turned on once in
 * Android's Accessibility settings (for an app from outside the Play Store: App info → ⋮ → Allow restricted settings).
 *
 *   {"t":"touch","a":"down|move|up","x","y"}   the finger follows the PC's mouse live (x, y from 0 to 1)
 *   {"t":"tap","x","y","ms"}       a long ms is a long press
 *   {"t":"swipe","pts":[[x,y]…],"ms"}
 *   {"t":"key","k":"back|home|recents|notifications|backspace|enter"}
 *   {"t":"text","s":"…"}           typed into the focused field
 */
class ControlService : AccessibilityService() {
    override fun onServiceConnected() {
        current = this
    }

    override fun onUnbind(intent: Intent?): Boolean {
        current = null
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        current = null
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) = Unit
    override fun onInterrupt() = Unit

    // live finger: Android continues a stroke only after its last piece finished, so one short piece at a time;
    // moves that arrive meanwhile are joined into the next piece. Touched only on the main thread.
    private val main = android.os.Handler(android.os.Looper.getMainLooper())
    private var stroke: GestureDescription.StrokeDescription? = null
    private var at: Pair<Float, Float>? = null       // where the finger is now
    private var target: Pair<Float, Float>? = null   // where the mouse has gone since
    private var lifting = false
    private var busy = false
    private var gen = 0 // each finger-down; callbacks from an older stroke are ignored

    // safety: a finger never stays down without news from the PC (window closed or link lost mid-drag)
    private val liftIfSilent: Runnable = Runnable { lift() }

    /** Lifts a finger that is still down, where it is. Also called when the screen share ends. */
    fun lift() {
        main.post {
            main.removeCallbacks(liftIfSilent)
            val now = at ?: return@post
            target = now
            lifting = true
            if (!busy) next()
        }
    }

    private fun touch(a: String, x: Float, y: Float) = main.post {
        main.removeCallbacks(liftIfSilent)
        if (a != "up") main.postDelayed(liftIfSilent, SILENT_LIFT_MS)
        when (a) {
            "down" -> {
                gen++; stroke = null; at = x to y; target = x to y; lifting = false; busy = false
                next()
            }
            "move" -> if (at != null) { target = x to y; if (!busy) next() }
            "up" -> if (at != null) { target = x to y; lifting = true; if (!busy) next() }
        }
    }

    private fun next() {
        val from = at ?: return
        val to = target ?: from
        val last = lifting
        val path = Path().apply { moveTo(from.first, from.second); lineTo(to.first, to.second) }
        val piece = stroke?.continueStroke(path, 0, PIECE_MS, !last)
            ?: GestureDescription.StrokeDescription(path, 0, PIECE_MS, !last)
        busy = true
        at = to
        stroke = if (last) null else piece
        val mine = gen
        val sent = dispatchGesture(GestureDescription.Builder().addStroke(piece).build(), object : GestureResultCallback() {
            override fun onCompleted(g: GestureDescription?) { if (mine == gen) pieceDone(last) }
            override fun onCancelled(g: GestureDescription?) { if (mine == gen) { stroke = null; at = null; busy = false } }
        }, main)
        if (!sent) { stroke = null; at = null; busy = false }
    }

    private fun pieceDone(wasLast: Boolean) {
        busy = false
        if (wasLast) { at = null; return }
        if (lifting || target != at) next() // more to do; otherwise the finger stays down and waits
    }

    fun handle(m: JSONObject) {
        when (m.optString("t")) {
            "touch" -> {
                val (x, y) = toScreen(m.optDouble("x"), m.optDouble("y"))
                touch(m.optString("a"), x, y)
            }
            "tap" -> {
                val (x, y) = toScreen(m.optDouble("x"), m.optDouble("y"))
                gesture(Path().apply { moveTo(x, y); lineTo(x, y) }, m.optLong("ms", 60))
            }
            "swipe" -> {
                val pts = m.optJSONArray("pts") ?: return
                if (pts.length() < 2) return
                val path = Path()
                for (i in 0 until pts.length()) {
                    val p = pts.optJSONArray(i) ?: continue
                    val (x, y) = toScreen(p.optDouble(0), p.optDouble(1))
                    if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
                }
                gesture(path, m.optLong("ms", 250))
            }
            "key" -> when (m.optString("k")) {
                "back" -> performGlobalAction(GLOBAL_ACTION_BACK)
                "home" -> performGlobalAction(GLOBAL_ACTION_HOME)
                "recents" -> performGlobalAction(GLOBAL_ACTION_RECENTS)
                "notifications" -> performGlobalAction(GLOBAL_ACTION_NOTIFICATIONS)
                "backspace" -> edit(delete = 1)
                "enter" -> enter()
            }
            "text" -> m.optString("s").takeIf { it.isNotEmpty() }?.let { edit(insert = it) }
        }
    }

    private fun gesture(path: Path, ms: Long) {
        val d = ms.coerceIn(1, GestureDescription.getMaxGestureDuration())
        dispatchGesture(GestureDescription.Builder().addStroke(GestureDescription.StrokeDescription(path, 0, d)).build(), null, null)
    }

    private fun toScreen(x: Double, y: Double): Pair<Float, Float> {
        val real = DisplayMetrics()
        @Suppress("DEPRECATION")
        getSystemService(WindowManager::class.java).defaultDisplay.getRealMetrics(real)
        return (x.coerceIn(0.0, 1.0) * (real.widthPixels - 1)).toFloat() to (y.coerceIn(0.0, 1.0) * (real.heightPixels - 1)).toFloat()
    }

    // what this service last typed: an app updates its field a moment after ACTION_SET_TEXT, so a quick next key
    // must build on this instead of re-reading the field (that lost letters)
    private var typedIn: AccessibilityNodeInfo? = null
    private var typedText = ""
    private var typedCursor = 0
    private var typedAt = 0L

    /** Types [insert] at the cursor of the focused field, or removes [delete] characters before it (Backspace). */
    private fun edit(insert: String = "", delete: Int = 0) {
        val node = rootInActiveWindow?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return
        val recent = node == typedIn && android.os.SystemClock.uptimeMillis() - typedAt < TYPING_FRESH_MS
        val text: String
        var start: Int
        var end: Int
        if (recent) {
            text = typedText; start = typedCursor; end = typedCursor
        } else {
            node.refresh()
            text = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && node.isShowingHintText) "" else node.text?.toString().orEmpty()
            start = node.textSelectionStart.takeIf { it in 0..text.length } ?: text.length
            end = node.textSelectionEnd.takeIf { it in start..text.length } ?: start
        }
        if (delete > 0 && start == end) start = (start - delete).coerceAtLeast(0)
        val next = text.substring(0, start) + insert + text.substring(end)
        val cursor = start + insert.length
        node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, next)
        })
        node.performAction(AccessibilityNodeInfo.ACTION_SET_SELECTION, Bundle().apply {
            putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, cursor)
            putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, cursor)
        })
        typedIn = node; typedText = next; typedCursor = cursor; typedAt = android.os.SystemClock.uptimeMillis()
    }

    private fun enter() {
        val node = rootInActiveWindow?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            node.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
        } else {
            edit(insert = "\n")
        }
    }

    companion object {
        private const val PIECE_MS = 16L
        private const val SILENT_LIFT_MS = 1_000L
        private const val TYPING_FRESH_MS = 1_500L

        @Volatile var current: ControlService? = null
            private set

        /** Is "Island Link" turned on in Android's Accessibility settings? */
        fun isOn(ctx: Context): Boolean {
            val list = Settings.Secure.getString(ctx.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
            return list.split(':').mapNotNull { ComponentName.unflattenFromString(it) }
                .any { it.packageName == ctx.packageName && it.className == ControlService::class.java.name }
        }
    }
}

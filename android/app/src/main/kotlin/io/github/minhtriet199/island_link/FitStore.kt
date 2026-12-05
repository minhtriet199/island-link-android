package io.github.minhtriet199.island_link

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * The phone's copy of the fitness log (the PC's `fit` tracker), kept here in native code so syncing works with the
 * app closed. Same format as the PC: log.jsonl is append-only, the newest "mod" per id wins (the Dart side folds it).
 * New entries also go to outbox.jsonl until the PC confirms them. Wire format: island-link-pc fit.go.
 */
class FitStore(ctx: Context) {
    private val dir = File(ctx.filesDir, "fit").apply { mkdirs() }
    private val log = File(dir, "log.jsonl")
    private val outbox = File(dir, "outbox.jsonl")
    private val plan = File(dir, "plan.json")
    private val planOut = File(dir, "plan-out.json") // plan changes the PC hasn't confirmed yet
    private var planSent = "" // the plan-out.json text riding on the request in flight
    private val prefs = ctx.getSharedPreferences("fit", Context.MODE_PRIVATE)
    private var sent = 0 // outbox lines already sent on this connection, waiting for the PC's "got"

    /** PC log lines this phone has (the sync position). */
    private var pcLines: Int
        get() = prefs.getInt("pcLines", 0)
        set(v) = prefs.edit().putInt("pcLines", v).apply()

    /**
     * A plan change made here (Plan screen, coach Import). Shows at once (merged into the local plan.json) and
     * waits in plan-out.json for the next sync, so it works offline like log entries do.
     */
    @Synchronized
    fun patchPlan(patch: String) {
        val p = JSONObject(patch)
        plan.writeText(merge(plan(), p).toString())
        planOut.writeText(merge(runCatching { JSONObject(planOut.readText()) }.getOrDefault(JSONObject()), p, keepNull = true).toString())
    }

    @Synchronized
    fun add(entry: String) {
        val line = JSONObject(entry).toString() + "\n" // one compact line
        log.appendText(line)
        outbox.appendText(line)
    }

    /** What the Dart screen reads: the whole log + plan. */
    @Synchronized
    fun read(): String = JSONObject()
        .put("log", if (log.exists()) log.readText() else "")
        .put("plan", if (plan.exists()) plan.readText() else "null")
        .put("pending", lines(outbox).size)
        .toString()

    /** A new connection: whatever wasn't confirmed goes again (the PC folds duplicates by id). */
    @Synchronized
    fun connected() {
        sent = 0
    }

    /**
     * The message that asks the PC for news and hands over the outbox lines not sent yet. Replies come back in
     * order on one connection and each says how many lines it got, so two quick taps can't drop each other's line.
     */
    @Synchronized
    fun request(): JSONObject {
        val out = lines(outbox).drop(sent).take(CHUNK)
        sent += out.size
        planSent = if (planOut.exists()) planOut.readText() else ""
        return JSONObject().put("t", "fit").put("since", pcLines).put("entries", JSONArray(out.map(::JSONObject)))
            .apply { if (planSent.isNotEmpty()) put("plan", JSONObject(planSent)) }
    }

    /** The PC's lines and plan. Returns true when another round is needed (more PC lines, or more outbox). */
    @Synchronized
    fun receive(m: JSONObject): Boolean {
        val rows = m.optJSONArray("entries") ?: JSONArray()
        if (rows.length() > 0) log.appendText((0 until rows.length()).joinToString("") { rows.getJSONObject(it).toString() + "\n" })
        m.optJSONObject("plan")?.let { plan.writeText(it.toString()) }
        pcLines = m.optInt("n", pcLines)
        if (m.optBoolean("ack")) {
            if (planSent.isNotEmpty() && planOut.exists() && planOut.readText() == planSent) planOut.delete() // confirmed
            planSent = ""
            val got = m.optInt("got").coerceIn(0, sent)
            val left = lines(outbox).drop(got)
            outbox.writeText(left.joinToString("") { "$it\n" })
            sent -= got
            return m.optBoolean("more") || left.size > sent // more PC lines, or lines added since
        }
        return m.optBoolean("more")
    }

    /** plan.json as the PC sent it ({} before the first sync). */
    @Synchronized
    fun plan(): JSONObject = runCatching { JSONObject(plan.readText()) }.getOrDefault(JSONObject())

    /** Today's water (ml) and when the last one was logged: newest mod per id, deleted ones out (the reminder). */
    @Synchronized
    fun waterToday(): Pair<Int, java.time.LocalTime?> {
        val today = java.time.LocalDate.now().toString()
        val newest = HashMap<String, JSONObject>()
        for (l in lines(log)) {
            val e = runCatching { JSONObject(l) }.getOrNull() ?: continue
            if (e.optString("k") != "water" || e.optString("day") != today) continue
            val id = e.optString("id")
            if (e.optLong("mod") >= (newest[id]?.optLong("mod") ?: -1)) newest[id] = e
        }
        val water = newest.values.filter { !it.optBoolean("del") }
        val last = water.maxOfOrNull { it.optString("time") }?.let { runCatching { java.time.LocalTime.parse(it) }.getOrNull() }
        return water.sumOf { it.optInt("val") } to last
    }

    /** The PC's plan merge, same rules (fit.go fitPlanPatch): "days" and "remind" merge per key, null removes. */
    private fun merge(old: JSONObject, patch: JSONObject, keepNull: Boolean = false): JSONObject {
        for (k in patch.keys()) {
            val v = patch.get(k)
            val inner = old.optJSONObject(k)
            if ((k == "days" || k == "remind") && v is JSONObject) {
                val o = inner ?: JSONObject()
                for (dk in v.keys()) if (v.isNull(dk) && !keepNull) o.remove(dk) else o.put(dk, v.get(dk))
                old.put(k, o)
            } else {
                old.put(k, v)
            }
        }
        return old
    }

    private fun lines(f: File) = if (f.exists()) f.readLines().filter { it.isNotBlank() } else emptyList()

    companion object {
        const val CHUNK = 300
        @Volatile private var instance: FitStore? = null
        fun get(ctx: Context) = instance ?: synchronized(this) { instance ?: FitStore(ctx.applicationContext).also { instance = it } }
    }
}

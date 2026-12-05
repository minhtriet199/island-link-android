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
    private val prefs = ctx.getSharedPreferences("fit", Context.MODE_PRIVATE)
    private var inFlight = 0 // outbox lines sent, waiting for the PC's ack

    /** PC log lines this phone has (the sync position). */
    private var pcLines: Int
        get() = prefs.getInt("pcLines", 0)
        set(v) = prefs.edit().putInt("pcLines", v).apply()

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

    /** The message that asks the PC for news and hands over the outbox. */
    @Synchronized
    fun request(): JSONObject {
        val out = lines(outbox).take(CHUNK)
        inFlight = out.size
        return JSONObject().put("t", "fit").put("since", pcLines).put("entries", JSONArray(out.map(::JSONObject)))
    }

    /** The PC's lines and plan. Returns true when another round is needed (more PC lines, or more outbox). */
    @Synchronized
    fun receive(m: JSONObject): Boolean {
        val rows = m.optJSONArray("entries") ?: JSONArray()
        if (rows.length() > 0) log.appendText((0 until rows.length()).joinToString("") { rows.getJSONObject(it).toString() + "\n" })
        m.optJSONObject("plan")?.let { plan.writeText(it.toString()) }
        pcLines = m.optInt("n", pcLines)
        if (m.optBoolean("ack")) {
            val left = lines(outbox).drop(inFlight)
            outbox.writeText(left.joinToString("") { "$it\n" })
            inFlight = 0
            return m.optBoolean("more") || left.isNotEmpty()
        }
        return m.optBoolean("more")
    }

    private fun lines(f: File) = if (f.exists()) f.readLines().filter { it.isNotBlank() } else emptyList()

    companion object {
        const val CHUNK = 300
        @Volatile private var instance: FitStore? = null
        fun get(ctx: Context) = instance ?: synchronized(this) { instance ?: FitStore(ctx.applicationContext).also { instance = it } }
    }
}

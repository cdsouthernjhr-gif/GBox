package com.gamebox.console.player

import android.app.ActivityManager
import android.content.Context
import android.os.Process
import org.json.JSONObject
import java.io.File
import java.lang.ref.WeakReference

/**
 * State of the built-in player. The player runs in its own process
 * (":player"), so a native crash of a core ends only that process and every
 * game starts with fresh native state. The player writes its state to a
 * file; GAMEBOX (and the on-device tests) read that file through the
 * "gamebox/emulator" channel, and tell a crash from the process id: a
 * player that says "starting"/"running" but whose process is gone crashed.
 */
object PlayerStatus {
    /** idle | starting | running | error | closed | crashed | reported */
    @Volatile var state: String = "idle"
    @Volatile var frames: Long = 0
    @Volatile var errorCode: Int? = null
    @Volatile var errorMessage: String? = null

    /** "load_game" when the core could not open the game file. */
    @Volatile var errorKind: String? = null
    @Volatile var core: String? = null
    @Volatile var rom: String? = null
    var activity: WeakReference<PlayerActivity>? = null
    private var file: File? = null

    /** Broadcast (to this package only) that asks a running player to close. */
    const val ACTION_CLOSE = "com.gamebox.console.player.CLOSE"
    private const val CRASH_MESSAGE = "The player stopped unexpectedly (the emulator core crashed)."

    fun init(context: Context) {
        if (file == null) file = File(context.filesDir, "player_status.json")
    }

    fun reset(core: String?, rom: String?) {
        state = "starting"
        frames = 0
        errorCode = null
        errorMessage = null
        errorKind = null
        this.core = core
        this.rom = rom
        persist()
    }

    fun toMap(): Map<String, Any?> = mapOf(
        "state" to state,
        "frames" to frames,
        "errorCode" to errorCode,
        "errorMessage" to errorMessage,
        "errorKind" to errorKind,
        "core" to core,
        "rom" to rom,
    )

    /**
     * Called by GAMEBOX just before it starts the player, so that a read
     * before the new player process has written its own state never sees
     * the previous game's state. Pid 0 means "not started yet".
     */
    fun launching(context: Context, core: String?, rom: String?) {
        init(context)
        runCatching {
            file!!.writeText(
                JSONObject().put("state", "starting").put("frames", 0).put("core", core ?: "")
                    .put("rom", rom ?: "").put("pid", 0).put("time", System.currentTimeMillis()).toString(),
            )
        }
    }

    /**
     * Ends a player process that is still alive (closing, or showing an
     * error) and waits until it is gone, at most [timeoutMs]. Otherwise
     * Android may start the next game inside that dying process.
     */
    fun stopPlayerProcess(context: Context, timeoutMs: Long = 3000) {
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return
        val name = context.packageName + ":player"
        fun pids() = runCatching {
            am.runningAppProcesses.orEmpty().filter { it.processName == name }.map { it.pid }
        }.getOrDefault(emptyList())
        val running = pids()
        if (running.isEmpty()) return
        running.forEach { Process.killProcess(it) }
        val end = System.currentTimeMillis() + timeoutMs
        while (pids().isNotEmpty() && System.currentTimeMillis() < end) Thread.sleep(50)
    }

    /** Pending launches older than this without a player process count as failed. */
    private const val LAUNCH_TIMEOUT_MS = 30_000L

    private fun gone(context: Context, j: JSONObject): Boolean {
        val pid = j.optInt("pid")
        if (pid <= 0) return System.currentTimeMillis() - j.optLong("time") > LAUNCH_TIMEOUT_MS
        return !isAlive(context, pid)
    }

    /** Writes the state with this process id. Never throws. */
    fun persist() {
        val f = file ?: return
        runCatching {
            f.writeText(
                JSONObject()
                    .put("state", state)
                    .put("frames", frames)
                    .put("core", core ?: "")
                    .put("rom", rom ?: "")
                    .put("errorMessage", errorMessage ?: "")
                    .put("errorKind", errorKind ?: "")
                    .put("errorCode", errorCode ?: JSONObject.NULL)
                    .put("pid", Process.myPid())
                    .put("time", System.currentTimeMillis())
                    .toString(),
            )
        }
    }

    /**
     * The player's state as seen from another process (GAMEBOX). A player
     * that never closed and whose process is gone is reported as "crashed".
     */
    fun read(context: Context): Map<String, Any?> {
        init(context)
        val j = runCatching { JSONObject(file!!.readText()) }.getOrNull()
            ?: return mapOf("state" to "idle", "frames" to 0L)
        var st = j.optString("state", "idle")
        var message = j.optString("errorMessage").ifEmpty { null }
        if ((st == "starting" || st == "running") && gone(context, j)) {
            st = "crashed"
            message = message ?: CRASH_MESSAGE
        }
        return mapOf(
            "state" to st,
            "frames" to j.optLong("frames"),
            "errorCode" to (if (j.isNull("errorCode") || !j.has("errorCode")) null else j.optInt("errorCode")),
            "errorMessage" to message,
            "errorKind" to j.optString("errorKind").ifEmpty { null },
            "core" to j.optString("core").ifEmpty { null },
            "rom" to j.optString("rom").ifEmpty { null },
        )
    }

    /** Whether [pid] is a live process of this app. */
    private fun isAlive(context: Context, pid: Int): Boolean {
        if (pid <= 0) return false
        if (pid == Process.myPid()) return true
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return false
        return runCatching { am.runningAppProcesses?.any { it.pid == pid } == true }.getOrDefault(false)
    }

    /**
     * A report when the player of an earlier run stopped without closing
     * (crash), with the app's own log lines of that run. Reported once.
     */
    fun crashReport(context: Context): Map<String, Any?>? {
        init(context)
        val f = file ?: return null
        val j = runCatching { JSONObject(f.readText()) }.getOrNull() ?: return null
        val st = j.optString("state")
        val pid = j.optInt("pid")
        val crashedHere = st == "crashed"
        val diedEarlier = (st == "starting" || st == "running") && gone(context, j)
        if (!crashedHere && !diedEarlier) return null
        j.put("state", "reported")
        runCatching { f.writeText(j.toString()) }
        return mapOf(
            "core" to j.optString("core"),
            "rom" to j.optString("rom"),
            "frames" to j.optLong("frames"),
            "message" to j.optString("errorMessage").ifEmpty { CRASH_MESSAGE },
            "log" to logFor(pid),
        )
    }

    /** Last log lines of [pid] plus crash lines (apps can read their own log). */
    private fun logFor(pid: Int): String = runCatching {
        val p = Runtime.getRuntime().exec(arrayOf("logcat", "-d", "-v", "threadtime", "-t", "1500"))
        val lines = p.inputStream.bufferedReader().readLines()
        p.waitFor()
        val pidText = " $pid "
        lines.filter { l ->
            l.contains(pidText) || l.contains(" F DEBUG") || l.contains("Fatal signal") ||
                l.contains("AndroidRuntime") || l.contains("libretro", ignoreCase = true)
        }.takeLast(150).joinToString("\n")
    }.getOrDefault("")
}

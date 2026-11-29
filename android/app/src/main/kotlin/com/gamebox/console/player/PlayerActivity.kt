package com.gamebox.console.player

import android.app.AlertDialog
import android.app.UiModeManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.os.Bundle
import android.os.Process
import android.util.Log
import android.view.Gravity
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.TextView
import android.os.SystemClock
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.core.content.ContextCompat
import androidx.lifecycle.lifecycleScope
import com.swordfish.libretrodroid.GLRetroView
import com.swordfish.libretrodroid.GLRetroViewData
import com.swordfish.libretrodroid.ShaderConfig
import com.swordfish.libretrodroid.Variable
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.io.File
import java.lang.ref.WeakReference

/**
 * GAMEBOX's built-in player: runs a bundled libretro core (LibretroDroid)
 * full screen. No external emulator, core download or emulator settings.
 *
 * Extras (all strings):
 *  core       core name, e.g. "fceumm" (lib<core>_libretro_android.so, bundled)
 *  rom        absolute path of the game file (.cue for multi-file discs)
 *  system     folder with BIOS files (may not exist)
 *  saves      folder for battery saves (.srm) and save states (.state)
 *  title      game title (menu)
 *  touch      "auto" | "on" | "off" — on-screen controls
 *  layout     touch layout: "nes", "snes", "gba", "md", "ps1", "n64", "nds", "psp"
 *  shader     display filter: "default" | "sharp" | "crt" | "lcd" | "smooth"
 *  profile    GAMEBOX profile id (recorded with save states)
 *  ports      JSON {controller descriptor: port 0–3} from the player slots
 *  preset     performance preset: "low" | "balanced" | "high"
 *
 * Emulator (core) options changed in the pause menu are kept per core in
 * files/core_options/<core>.json and applied on every start.
 *
 * Controls: gamepad buttons by position (bottom = B, right = A, left = Y,
 * top = X, as on a SNES pad); TV remote D-pad = D-pad, OK = A, Menu = Start;
 * BACK (or the controller's Mode button) opens the pause menu.
 */
class PlayerActivity : ComponentActivity() {

    private lateinit var retroView: GLRetroView
    private var touch: TouchControls? = null
    private lateinit var romFile: File
    private lateinit var savesDir: File
    private var menuOpen = false

    /**
     * True once the core has rendered a frame (the game is loaded). Before
     * that, or after a load error, the core must not be asked for SRAM or
     * states: doing so crashes natively (seen in CI when a game failed to load).
     */
    @Volatile private var gameRunning = false

    /** GAMEBOX (another process) asks the player to close. */
    private val closeReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (!isFinishing) finish()
        }
    }
    private var closeReceiverRegistered = false

    /** Frame-rate overlay (Settings → Built-in player → Show frame rate). */
    private var fpsView: TextView? = null
    private var fpsFrames = 0
    private var fpsSince = 0L

    private val srmFile get() = File(savesDir, "${romFile.nameWithoutExtension}.srm")
    /** Slot 0 is `<game>.state` (as before 0.20), slots 1–9 `<game>.state1`… (RetroArch names). */
    private fun stateFile(slot: Int) =
        File(savesDir, "${romFile.nameWithoutExtension}.state${if (slot == 0) "" else slot.toString()}")

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        hideSystemBars()

        val core = intent.getStringExtra(EXTRA_CORE)
        val rom = intent.getStringExtra(EXTRA_ROM)
        PlayerStatus.init(this)
        PlayerStatus.reset(core, rom)
        PlayerStatus.activity = WeakReference(this)
        ContextCompat.registerReceiver(
            this, closeReceiver, IntentFilter(PlayerStatus.ACTION_CLOSE), ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        closeReceiverRegistered = true
        // A Java/Kotlin crash in the player is recorded for the report GAMEBOX
        // shows on its next start (native crashes are found in the log).
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { t, e ->
            PlayerStatus.state = "crashed"
            PlayerStatus.errorMessage = e.stackTraceToString().take(4000)
            PlayerStatus.persist()
            previous?.uncaughtException(t, e)
        }
        val coreFile = core?.let { File(applicationInfo.nativeLibraryDir, "lib${it}_libretro_android.so") }
        if (core == null || rom == null || coreFile == null) return fail("The game could not be started (missing core or game).")
        if (!coreFile.isFile) return fail("The $core emulator is not part of this GAMEBOX build.")
        romFile = File(rom)
        if (!romFile.canRead()) return fail("GAMEBOX cannot read the game file:\n$rom")
        savesDir = File(intent.getStringExtra(EXTRA_SAVES) ?: File(filesDir, "saves").path).apply { mkdirs() }
        // PPSSPP keeps its own assets (fonts, flash0) in a private system
        // folder, extracted from the APK on the first PSP game.
        val systemDir = if (core == "ppsspp") {
            File(filesDir, "system/ppsspp").also { if (!preparePpssppAssets(it)) return fail("PSP support files could not be prepared.") }
        } else {
            File(intent.getStringExtra(EXTRA_SYSTEM) ?: File(filesDir, "system").path).apply { mkdirs() }
        }

        val data = GLRetroViewData(this).apply {
            coreFilePath = coreFile.absolutePath
            gameFilePath = romFile.absolutePath
            systemDirectory = systemDir.absolutePath
            savesDirectory = savesDir.absolutePath
            saveRAMState = srmFile.takeIf { it.isFile }?.readBytes()
            variables = startVariables(core)
            shader = shaderFor(intent.getStringExtra(EXTRA_SHADER))
            // The safer audio path; low-latency mode is not needed for these systems.
            preferLowLatencyAudio = false
        }
        retroView = GLRetroView(this, data)
        lifecycle.addObserver(retroView)

        val root = FrameLayout(this)
        root.setBackgroundColor(0xFF000000.toInt())
        root.addView(retroView, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT, Gravity.CENTER))
        if (wantsTouchControls()) {
            val pad = TouchControls(
                this,
                TouchControls.layoutFor(intent.getStringExtra(EXTRA_LAYOUT) ?: "nes"),
                send = { action, key -> retroView.sendKeyEvent(action, key, 0) },
                sendMotion = { source, x, y -> retroView.sendMotionEvent(source, x, y, 0) },
                onMenu = { showMenu() },
            )
            touch = pad
            root.addView(pad, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
        }
        if (intent.getStringExtra(EXTRA_FPS) == "on") {
            val v = TextView(this).apply {
                setTextColor(0xFFFFFFFF.toInt())
                setBackgroundColor(0x99000000.toInt())
                textSize = 14f
                setPadding(12, 6, 12, 6)
                text = "FPS –"
            }
            fpsView = v
            root.addView(v, FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.END))
        }
        setContentView(root)
        retroView.isFocusable = true
        retroView.requestFocus()

        lifecycleScope.launch {
            retroView.getGLRetroEvents().collect { e ->
                if (e is GLRetroView.GLRetroEvents.FrameRendered) {
                    gameRunning = true
                    PlayerStatus.frames++
                    fpsView?.let { v ->
                        // Frames the core actually rendered, counted over about one second.
                        val now = SystemClock.elapsedRealtime()
                        if (fpsSince == 0L) fpsSince = now
                        fpsFrames++
                        val elapsed = now - fpsSince
                        if (elapsed >= 1000) {
                            v.text = "FPS ${(fpsFrames * 1000 + elapsed / 2) / elapsed}"
                            fpsFrames = 0
                            fpsSince = now
                        }
                    }
                    if (PlayerStatus.state == "starting") {
                        PlayerStatus.state = "running"
                        PlayerStatus.persist()
                        Log.i(TAG, "GAMEBOX-Player: running ${intent.getStringExtra(EXTRA_CORE)}")
                    } else if (PlayerStatus.frames % 30 == 0L) {
                        // GAMEBOX reads the state from the file (another process).
                        PlayerStatus.persist()
                    }
                }
            }
        }
        lifecycleScope.launch {
            retroView.getGLRetroErrors().collect { code ->
                gameRunning = false
                PlayerStatus.errorCode = code
                // GAMEBOX offers other emulators when the game itself could not be opened.
                if (code == GLRetroView.ERROR_LOAD_GAME) PlayerStatus.errorKind = "load_game"
                val msg = when (code) {
                    GLRetroView.ERROR_LOAD_LIBRARY -> "The emulator core could not be loaded on this device."
                    GLRetroView.ERROR_LOAD_GAME -> "The emulator could not open this game. The file may be damaged, " +
                        "in an unsupported format, or need files that are missing (e.g. the .bin of a .cue)."
                    GLRetroView.ERROR_GL_NOT_COMPATIBLE -> "This device's graphics are not supported by the emulator."
                    else -> "The emulator stopped with an error ($code)."
                }
                fail(msg)
            }
        }
    }

    /**
     * Extracts PPSSPP's assets (bundled as assets/ppsspp.zip) into
     * [systemDir]/PPSSPP once; a marker file records the APK version.
     */
    private fun preparePpssppAssets(systemDir: File): Boolean = runCatching {
        val target = File(systemDir, "PPSSPP")
        val marker = File(target, ".gamebox-version")
        @Suppress("DEPRECATION")
        val version = packageManager.getPackageInfo(packageName, 0).versionCode.toString()
        if (marker.isFile && marker.readText() == version) return@runCatching true
        target.deleteRecursively()
        target.mkdirs()
        val root = target.canonicalPath + File.separator
        java.util.zip.ZipInputStream(assets.open("ppsspp.zip")).use { zip ->
            while (true) {
                val e = zip.nextEntry ?: break
                val out = File(target, e.name)
                // Never write outside the folder.
                if (!out.canonicalPath.startsWith(root)) continue
                if (e.isDirectory) {
                    out.mkdirs()
                } else {
                    out.parentFile?.mkdirs()
                    out.outputStream().use { zip.copyTo(it) }
                }
            }
        }
        marker.writeText(version)
        true
    }.getOrDefault(false)

    /** Core options that make the bundled cores work without a BIOS where possible. */
    private fun coreVariables(core: String): Array<Variable> = when (core) {
        // PCSX ReARMed has a built-in BIOS replacement; a real BIOS in the
        // system folder is used automatically when present.
        "pcsx_rearmed" -> arrayOf(Variable("pcsx_rearmed_drc", "enabled"))
        "genesis_plus_gx" -> arrayOf(Variable("genesis_plus_gx_bram", "per game"))
        // Touch screen through LibretroDroid's pointer; both screens stacked.
        "desmume" -> arrayOf(Variable("desmume_pointer_type", "touch"), Variable("desmume_screens_layout", "top/bottom"))
        else -> arrayOf()
    }

    /**
     * Built-in defaults, then the performance preset, then the options the
     * user changed for this core (those always win).
     */
    private fun startVariables(core: String): Array<Variable> {
        val m = LinkedHashMap<String, String>()
        for (v in coreVariables(core)) m[v.key!!] = v.value!!
        m.putAll(presetVariables(core, intent.getStringExtra(EXTRA_PRESET)))
        m.putAll(CoreOptions.load(this, core))
        return m.map { (k, v) -> Variable(k, v) }.toTypedArray()
    }

    /**
     * Performance presets: "balanced" changes nothing (the cores' defaults).
     * Option names and values are the cores' own (libretro_core_options.h of
     * PPSSPP, Mupen64Plus-Next, PCSX ReARMed, DeSmuME); a core ignores
     * values it doesn't know.
     */
    private fun presetVariables(core: String, preset: String?): Map<String, String> = when (preset) {
        "low" -> when (core) {
            "ppsspp" -> mapOf("ppsspp_internal_resolution" to "480x272")
            "mupen64plus_next_gles3" -> mapOf("mupen64plus-43screensize" to "320x240", "mupen64plus-EnableNativeResFactor" to "0")
            "pcsx_rearmed" -> mapOf("pcsx_rearmed_frameskip_type" to "auto")
            "desmume" -> mapOf("desmume_internal_resolution" to "256x192", "desmume_frameskip" to "1")
            else -> emptyMap()
        }
        "high" -> when (core) {
            "ppsspp" -> mapOf("ppsspp_internal_resolution" to "1440x816")
            "mupen64plus_next_gles3" -> mapOf("mupen64plus-43screensize" to "1280x960")
            "desmume" -> mapOf("desmume_internal_resolution" to "512x384")
            "pcsx_rearmed" -> mapOf("pcsx_rearmed_neon_enhancement_enable" to "enabled")
            else -> emptyMap()
        }
        else -> emptyMap()
    }

    private fun shaderFor(name: String?): ShaderConfig = when (name) {
        "sharp" -> ShaderConfig.Sharp
        "crt" -> ShaderConfig.CRT
        "lcd" -> ShaderConfig.LCD
        "smooth" -> ShaderConfig.CUT2()
        else -> ShaderConfig.Default
    }

    private fun wantsTouchControls(): Boolean = when (intent.getStringExtra(EXTRA_TOUCH)) {
        "on" -> true
        "off" -> false
        else -> {
            val tv = (getSystemService(Context.UI_MODE_SERVICE) as UiModeManager).currentModeType ==
                Configuration.UI_MODE_TYPE_TELEVISION
            !tv && !hasGamepad()
        }
    }

    private fun hasGamepad(): Boolean = InputDevice.getDeviceIds().any { id ->
        val d = InputDevice.getDevice(id) ?: return@any false
        !d.isVirtual && (d.sources and InputDevice.SOURCE_GAMEPAD == InputDevice.SOURCE_GAMEPAD ||
            d.sources and InputDevice.SOURCE_JOYSTICK == InputDevice.SOURCE_JOYSTICK)
    }

    // ---- input ----

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (!::retroView.isInitialized || menuOpen) return super.dispatchKeyEvent(event)
        val code = event.keyCode
        if (code == KeyEvent.KEYCODE_BACK || code == KeyEvent.KEYCODE_BUTTON_MODE || code == KeyEvent.KEYCODE_ESCAPE) {
            if (event.action == KeyEvent.ACTION_UP) showMenu()
            return true
        }
        if (code == KeyEvent.KEYCODE_VOLUME_UP || code == KeyEvent.KEYCODE_VOLUME_DOWN || code == KeyEvent.KEYCODE_VOLUME_MUTE) {
            return super.dispatchKeyEvent(event)
        }
        val mapped = mapKey(code) ?: return super.dispatchKeyEvent(event)
        if (event.action == KeyEvent.ACTION_DOWN || event.action == KeyEvent.ACTION_UP) {
            if (event.repeatCount == 0 || event.action == KeyEvent.ACTION_UP) {
                retroView.sendKeyEvent(event.action, mapped, portOf(event.device))
            }
            // A physical controller in use: hide the on-screen controls.
            if (event.source and InputDevice.SOURCE_GAMEPAD == InputDevice.SOURCE_GAMEPAD) touch?.visibility = View.GONE
        }
        return true
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        if (::retroView.isInitialized && !menuOpen &&
            event.source and InputDevice.SOURCE_JOYSTICK == InputDevice.SOURCE_JOYSTICK &&
            event.action == MotionEvent.ACTION_MOVE
        ) {
            val port = portOf(event.device)
            retroView.sendMotionEvent(GLRetroView.MOTION_SOURCE_DPAD,
                event.getAxisValue(MotionEvent.AXIS_HAT_X), event.getAxisValue(MotionEvent.AXIS_HAT_Y), port)
            retroView.sendMotionEvent(GLRetroView.MOTION_SOURCE_ANALOG_LEFT,
                event.getAxisValue(MotionEvent.AXIS_X), event.getAxisValue(MotionEvent.AXIS_Y), port)
            retroView.sendMotionEvent(GLRetroView.MOTION_SOURCE_ANALOG_RIGHT,
                event.getAxisValue(MotionEvent.AXIS_Z), event.getAxisValue(MotionEvent.AXIS_RZ), port)
            touch?.visibility = View.GONE
            return true
        }
        return super.dispatchGenericMotionEvent(event)
    }

    /** Player slots chosen under Controllers (descriptor → port), if any. */
    private val assignedPorts: Map<String, Int> by lazy {
        runCatching {
            val j = JSONObject(intent.getStringExtra(EXTRA_PORTS) ?: "{}")
            j.keys().asSequence().associateWith { j.getInt(it).coerceIn(0, 3) }
        }.getOrDefault(emptyMap())
    }

    /** Local multiplayer: the assigned slot, else Android's controller number. */
    private fun portOf(device: InputDevice?): Int =
        device?.descriptor?.let { assignedPorts[it] } ?: ((device?.controllerNumber ?: 1) - 1).coerceIn(0, 3)

    // ---- pause menu, saves ----

    private fun showMenu() {
        if (menuOpen || isFinishing) return
        menuOpen = true
        // Stops the emulation thread while the menu is open. While it is
        // stopped, the core is called directly (useEmulationThread = false).
        retroView.onPause()
        var chosen = 0
        val items = arrayOf("Resume", "Save state…", "Load state…", "Restart game", "Emulator options", "Quit to GAMEBOX")
        AlertDialog.Builder(this)
            .setTitle(intent.getStringExtra(EXTRA_TITLE) ?: "Paused")
            .setItems(items) { _, which -> chosen = which }
            .setOnDismissListener {
                when (chosen) {
                    1, 2 -> {
                        // Stays paused until a slot is chosen (or cancelled).
                        chooseSlot(save = chosen == 1) { resumeFromMenu() }
                        return@setOnDismissListener
                    }
                    3 -> runCatching { retroView.reset(false) }
                    4 -> {
                        // Stays paused until the options are closed.
                        showCoreOptions { resumeFromMenu() }
                        return@setOnDismissListener
                    }
                    5 -> {
                        saveSram()
                        finish()
                        return@setOnDismissListener
                    }
                }
                resumeFromMenu()
            }
            .show()
    }

    private fun resumeFromMenu() {
        menuOpen = false
        // The pause is not counted in the frame rate.
        fpsFrames = 0
        fpsSince = 0L
        if (!isFinishing) {
            retroView.onResume()
            hideSystemBars()
        }
    }

    /**
     * The running core's own options (each core declares them with their
     * choices). A choice is applied to the core at once and saved for this
     * core; some cores only use it after the game is restarted.
     */
    private fun showCoreOptions(onDone: () -> Unit) {
        val core = intent.getStringExtra(EXTRA_CORE) ?: return onDone()
        val options = runCatching { retroView.getVariables() }.getOrDefault(arrayOf())
            .mapNotNull { CoreOptions.Option.parse(it) }
        if (options.isEmpty()) {
            toast("This emulator has no options")
            return onDone()
        }
        val labels = options.map { "${it.label}: ${it.value}" }.toTypedArray()
        var next: (() -> Unit)? = null
        AlertDialog.Builder(this)
            .setTitle("Emulator options (${CoreOptions.displayName(core)})")
            .setItems(labels) { _, which ->
                val o = options[which]
                next = { chooseCoreOption(core, o) { showCoreOptions(onDone) } }
            }
            .setNeutralButton("Reset all") { _, _ ->
                next = {
                    CoreOptions.reset(this, core)
                    runCatching { retroView.updateVariables(*options.map { Variable(it.key, it.choices.first()) }.toTypedArray()) }
                    runCatching { retroView.updateVariables(*coreVariables(core)) }
                    toast("Options reset. Restart the game if something looks wrong.")
                    onDone()
                }
            }
            .setPositiveButton("Close", null)
            .setOnDismissListener { (next ?: onDone)() }
            .show()
    }

    private fun chooseCoreOption(core: String, o: CoreOptions.Option, onDone: () -> Unit) {
        AlertDialog.Builder(this)
            .setTitle(o.label)
            .setSingleChoiceItems(o.choices.toTypedArray(), o.choices.indexOf(o.value).coerceAtLeast(0)) { d, which ->
                val value = o.choices[which]
                if (value != o.value) {
                    runCatching { retroView.updateVariables(Variable(o.key, value)) }
                    CoreOptions.save(this, core, o.key, value)
                    toast("Saved. Some options apply after \"Restart game\".")
                }
                d.dismiss()
            }
            .setOnDismissListener { onDone() }
            .show()
    }

    /** Slot list (0–9) to save into or load from; loading lists only used slots. */
    private fun chooseSlot(save: Boolean, onDone: () -> Unit) {
        if (!gameRunning) {
            toast("The game has not started yet")
            return onDone()
        }
        val slots = (0..9).filter { save || stateFile(it).isFile }
        if (slots.isEmpty()) {
            toast("No saved state yet")
            return onDone()
        }
        val labels = slots.map { slot ->
            val f = stateFile(slot)
            if (f.isFile) "Slot $slot · ${java.text.DateFormat.getDateTimeInstance().format(java.util.Date(f.lastModified()))}"
            else "Slot $slot · empty"
        }.toTypedArray()
        var picked: Int? = null
        AlertDialog.Builder(this)
            .setTitle(if (save) "Save state to…" else "Load state from…")
            .setItems(labels) { _, which -> picked = slots[which] }
            .setOnDismissListener {
                picked?.let { if (save) saveState(it) else loadState(it) }
                onDone()
            }
            .show()
    }

    /**
     * Called while the emulation thread is stopped (menu open). The slot's
     * previous state is kept as `.bak`; a `.json` next to the state records
     * the core, the GAMEBOX build that bundled it, the time and the SHA-256
     * (states only load in the same core, often only the same version).
     */
    private fun saveState(slot: Int) {
        val f = stateFile(slot)
        val ok = runCatching {
            val bytes = retroView.serializeState(false)
            if (bytes.isEmpty()) error("empty state")
            if (f.isFile) f.copyTo(File(f.path + ".bak"), overwrite = true)
            val tmp = File(f.path + ".tmp")
            tmp.writeBytes(bytes)
            if (!tmp.renameTo(f)) { tmp.copyTo(f, overwrite = true); tmp.delete() }
            @Suppress("DEPRECATION")
            val info = packageManager.getPackageInfo(packageName, 0)
            metaFile(f).writeText(
                JSONObject()
                    .put("core", intent.getStringExtra(EXTRA_CORE) ?: "")
                    .put("gameboxVersion", info.versionName ?: "")
                    .put("gameboxVersionCode", info.versionCode)
                    .put("profile", intent.getStringExtra(EXTRA_PROFILE) ?: "")
                    .put("slot", slot)
                    .put("createdAt", System.currentTimeMillis())
                    .put("size", bytes.size)
                    .put("sha256", sha256(bytes))
                    .toString(),
            )
        }.isSuccess
        toast(if (ok) "State saved to slot $slot" else "Could not save the state")
    }

    /** Called while the emulation thread is stopped (menu open). */
    private fun loadState(slot: Int) {
        val f = stateFile(slot)
        if (!f.isFile) return toast("Slot $slot is empty")
        val bytes = runCatching { f.readBytes() }.getOrNull() ?: return toast("Could not read the state")
        val meta = runCatching { JSONObject(metaFile(f).readText()) }.getOrNull()
        if (meta != null) {
            val want = meta.optString("sha256")
            if (want.isNotEmpty() && want != sha256(bytes)) return toast("This state file is damaged; it was not loaded")
            val core = meta.optString("core")
            if (core.isNotEmpty() && core != intent.getStringExtra(EXTRA_CORE)) {
                return toast("This state was made by another emulator ($core); it was not loaded")
            }
        }
        val ok = runCatching { retroView.unserializeState(bytes, false) }.getOrDefault(false)
        toast(
            if (ok) "State loaded from slot $slot"
            else "Could not load the state (made with another emulator version?)",
        )
    }

    private fun metaFile(state: File) = File(state.path + ".json")

    private fun sha256(bytes: ByteArray): String =
        java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    /**
     * Battery saves (SRAM) are written whenever the player is left. Only
     * called while emulation is stopped: after the lifecycle paused the view
     * (onPause) or with the menu open.
     */
    private fun saveSram() {
        if (!::retroView.isInitialized || !::savesDir.isInitialized || !gameRunning) return
        runCatching {
            val bytes = retroView.serializeSRAM(false)
            if (bytes.isNotEmpty()) srmFile.writeBytes(bytes)
        }
    }

    override fun onDestroy() {
        if (closeReceiverRegistered) {
            runCatching { unregisterReceiver(closeReceiver) }
            closeReceiverRegistered = false
        }
        super.onDestroy()
        if (PlayerStatus.state != "error") PlayerStatus.state = "closed"
        PlayerStatus.persist()
        if (PlayerStatus.activity?.get() === this) PlayerStatus.activity = null
        // The player has its own process. Ending it here gives the next game
        // a fresh process: libretro cores keep global native state that is
        // not safe to reuse for another game (seen in CI as crashes in
        // LibretroDroid after several games in one process).
        if (isFinishing) Process.killProcess(Process.myPid())
    }

    override fun onPause() {
        // The view observes the lifecycle and has paused emulation by now
        // (ON_PAUSE is dispatched before Activity.onPause on API 29+).
        super.onPause()
        saveSram()
    }

    // ---- helpers ----

    private fun fail(message: String) {
        PlayerStatus.state = "error"
        PlayerStatus.errorMessage = message
        Log.e(TAG, "GAMEBOX-Player: error: $message")
        PlayerStatus.persist()
        if (isFinishing) return
        AlertDialog.Builder(this)
            .setTitle("Cannot start the game")
            .setMessage(message)
            .setPositiveButton("Back to GAMEBOX") { _, _ -> finish() }
            .setOnCancelListener { finish() }
            .show()
    }

    private fun toast(msg: String) = Toast.makeText(this, msg, Toast.LENGTH_SHORT).show()

    @Suppress("DEPRECATION")
    private fun hideSystemBars() {
        window.decorView.systemUiVisibility = (View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_FULLSCREEN or
            View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
            View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_STABLE)
    }

    companion object {
        private const val TAG = "GameboxPlayer"
        const val EXTRA_CORE = "core"
        const val EXTRA_ROM = "rom"
        const val EXTRA_SYSTEM = "system"
        const val EXTRA_SAVES = "saves"
        const val EXTRA_TITLE = "title"
        const val EXTRA_TOUCH = "touch"
        const val EXTRA_LAYOUT = "layout"
        const val EXTRA_SHADER = "shader"
        const val EXTRA_PROFILE = "profile"
        const val EXTRA_PORTS = "ports"
        const val EXTRA_PRESET = "preset"
        const val EXTRA_FPS = "fps"

        /**
         * Android key → key code LibretroDroid understands. Face buttons are
         * mapped by position (Android's A is the bottom button, which is
         * RetroPad B), so every pad plays like a SNES pad.
         */
        fun mapKey(code: Int): Int? = when (code) {
            KeyEvent.KEYCODE_BUTTON_A -> KeyEvent.KEYCODE_BUTTON_B
            KeyEvent.KEYCODE_BUTTON_B -> KeyEvent.KEYCODE_BUTTON_A
            KeyEvent.KEYCODE_BUTTON_X -> KeyEvent.KEYCODE_BUTTON_Y
            KeyEvent.KEYCODE_BUTTON_Y -> KeyEvent.KEYCODE_BUTTON_X
            KeyEvent.KEYCODE_BUTTON_L1, KeyEvent.KEYCODE_BUTTON_R1, KeyEvent.KEYCODE_BUTTON_L2, KeyEvent.KEYCODE_BUTTON_R2,
            KeyEvent.KEYCODE_BUTTON_THUMBL, KeyEvent.KEYCODE_BUTTON_THUMBR,
            KeyEvent.KEYCODE_BUTTON_START, KeyEvent.KEYCODE_BUTTON_SELECT,
            KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT -> code
            // TV remote / keyboard
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> KeyEvent.KEYCODE_BUTTON_A
            KeyEvent.KEYCODE_MENU -> KeyEvent.KEYCODE_BUTTON_START
            KeyEvent.KEYCODE_SPACE -> KeyEvent.KEYCODE_BUTTON_SELECT
            KeyEvent.KEYCODE_Z -> KeyEvent.KEYCODE_BUTTON_B
            KeyEvent.KEYCODE_X -> KeyEvent.KEYCODE_BUTTON_A
            else -> null
        }
    }
}

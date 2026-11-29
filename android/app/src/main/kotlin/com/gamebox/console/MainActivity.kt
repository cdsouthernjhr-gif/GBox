package com.gamebox.console

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.view.KeyEvent
import android.view.MotionEvent
import com.gamebox.console.controllers.ControllerManager
import com.gamebox.console.controllers.ControllerVibration
import com.gamebox.console.controllers.InputConfig
import com.gamebox.console.controllers.StickNavigator
import com.gamebox.console.controllers.RawInputStream
import com.gamebox.console.emulator.EmulatorLauncher
import com.gamebox.console.hardware.HardwareScanner
import com.gamebox.console.launcher.LauncherBridge
import com.gamebox.console.services.Background
import com.gamebox.console.services.ConnectivityMonitor
import com.gamebox.console.services.StorageEvents
import com.gamebox.console.storage.RomFiles
import com.gamebox.console.storage.StorageAccess
import com.gamebox.console.storage.StorageScanner
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Single activity hosting the Flutter UI. Registered for MAIN/LAUNCHER,
 * LEANBACK_LAUNCHER and HOME so it can act as the device launcher.
 */
class MainActivity : FlutterActivity() {

    companion object {
        private const val REQUEST_PICK_DIRECTORY = 4102
        private const val REQUEST_PICK_FILES = 4103
        private const val REQUEST_PICK_IMAGE = 4104
    }

    private lateinit var launcher: LauncherBridge
    private lateinit var connectivity: ConnectivityMonitor
    private val rawInput = RawInputStream()
    private val inputConfig = InputConfig()
    private val stickNavigator = StickNavigator(inputConfig) { super.dispatchKeyEvent(it) }
    private var launcherChannel: MethodChannel? = null
    private var pendingDirectoryResult: MethodChannel.Result? = null
    private var pendingFilesResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        launcher = LauncherBridge(this)
        connectivity = ConnectivityMonitor(applicationContext)
        val controllers = ControllerManager(applicationContext)

        MethodChannel(messenger, "gamebox/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "scan" -> Background.run(result) { HardwareScanner(applicationContext).scan() }
                "memory" -> Background.run(result) { HardwareScanner(applicationContext).memoryInfo() }
                "performance" -> Background.run(result) { HardwareScanner(applicationContext).performanceSnapshot() }
                "connectivity" -> result.success(connectivity.status())
                else -> result.notImplemented()
            }
        }

        launcherChannel = MethodChannel(messenger, "gamebox/launcher").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "isDefaultLauncher" -> result.success(launcher.isDefaultLauncher())
                    "requestDefaultLauncher" -> result.success(launcher.requestDefaultLauncher())
                    "openHomeSettings" -> result.success(launcher.openHomeSettings())
                    "openAndroidSettings" -> result.success(launcher.openAndroidSettings())
                    "openAppDetails" -> result.success(
                        launcher.openAppDetails(call.argument<String>("packageName") ?: packageName),
                    )
                    "listApps" -> Background.run(result) { launcher.listApps() }
                    "appImage" -> Background.run(result) {
                        launcher.appImage(
                            call.argument<String>("packageName")!!,
                            call.argument<Boolean>("banner") ?: false,
                        )
                    }
                    "launchApp" -> result.success(launcher.launchApp(call.argument<String>("packageName")!!))
                    "openUrl" -> result.success(launcher.openUrl(call.argument<String>("url")!!))
                    "installedVersions" -> Background.run(result) {
                        launcher.installedVersions(call.argument<List<String>>("packages") ?: emptyList())
                    }
                    else -> result.notImplemented()
                }
            }
        }

        MethodChannel(messenger, "gamebox/controllers").setMethodCallHandler { call, result ->
            when (call.method) {
                "list" -> result.success(controllers.listDevices())
                "setInputConfig" -> {
                    @Suppress("UNCHECKED_CAST")
                    inputConfig.update((call.arguments as? Map<String, Any?>) ?: emptyMap())
                    result.success(true)
                }
                "vibrate" -> result.success(
                    ControllerVibration.vibrate(
                        call.argument<Int>("deviceId") ?: -1,
                        (call.argument<Number>("durationMs") ?: 250).toLong(),
                        call.argument<Int>("amplitude") ?: 200,
                    ),
                )
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, "gamebox/storage").setMethodCallHandler { call, result ->
            when (call.method) {
                "volumes" -> Background.run(result) { StorageScanner(applicationContext).volumes() }
                "scanTree" -> Background.run(result) {
                    RomFiles(applicationContext).scanTree(
                        call.argument<String>("uri")!!,
                        (call.argument<List<String>>("extensions") ?: emptyList()).toSet(),
                        call.argument<Int>("maxDepth") ?: 8,
                        call.argument<Int>("maxFiles") ?: 20000,
                        call.argument<String>("subPath"),
                    )
                }
                "treeAccessible" -> Background.run(result) {
                    RomFiles(applicationContext).treeAccessible(call.argument<String>("uri")!!)
                }
                "existsMany" -> Background.run(result) {
                    val files = RomFiles(applicationContext)
                    (call.argument<List<String>>("uris") ?: emptyList()).map { files.exists(it) }
                }
                "hash" -> Background.run(result) { RomFiles(applicationContext).hash(call.argument<String>("uri")!!) }
                "readBytes" -> Background.run(result) {
                    RomFiles(applicationContext).readBytes(
                        call.argument<String>("uri")!!,
                        (call.argument<Number>("offset") ?: 0).toLong(),
                        call.argument<Int>("length") ?: 0,
                    )
                }
                "importImage" -> Background.run(result) {
                    RomFiles(applicationContext).importImage(
                        call.argument<String>("uri")!!,
                        call.argument<String>("dest")!!,
                        call.argument<Int>("maxDim") ?: 600,
                    )
                }
                "freeSpace" -> Background.run(result) {
                    try {
                        android.os.StatFs(call.argument<String>("path")!!).availableBytes
                    } catch (_: Exception) {
                        null
                    }
                }
                "copyToLocal" -> Background.run(result) {
                    RomFiles(applicationContext).copyToLocal(call.argument<String>("uri")!!, call.argument<String>("dest")!!)
                }
                "storageAccess" -> result.success(StorageAccess(this).status())
                "requestStorageAccess" -> result.success(StorageAccess(this).request())
                "ensureTreeDirs" -> Background.run(result) {
                    RomFiles(applicationContext).ensureDirs(
                        call.argument<String>("uri")!!, call.argument<List<String>>("paths") ?: emptyList())
                }
                "writeToTree" -> Background.run(result) {
                    RomFiles(applicationContext).writeToTree(
                        call.argument<String>("uri")!!, call.argument<String>("dir")!!,
                        call.argument<String>("name")!!, call.argument<String>("src")!!)
                }
                "listTreeNames" -> Background.run(result) {
                    RomFiles(applicationContext).listNames(call.argument<String>("uri")!!, call.argument<String>("dir")!!)
                }
                "copyFromLocal" -> Background.run(result) {
                    RomFiles(applicationContext).copyFromLocal(call.argument<String>("src")!!, call.argument<String>("dest")!!)
                }
                "describe" -> Background.run(result) {
                    val files = RomFiles(applicationContext)
                    (call.argument<List<String>>("uris") ?: emptyList()).map { files.describe(it) }
                }
                "deleteFile" -> Background.run(result) { RomFiles(applicationContext).delete(call.argument<String>("uri")!!) }
                "pickFiles" -> pickDocuments(result, arrayOf("*/*"), multiple = true, REQUEST_PICK_FILES)
                "pickImage" -> pickDocuments(result, arrayOf("image/*"), multiple = false, REQUEST_PICK_IMAGE)
                "pickDirectory" -> pickDirectory(result)
                "persistedDirectories" -> result.success(
                    contentResolver.persistedUriPermissions.map {
                        mapOf("uri" to it.uri.toString(), "read" to it.isReadPermission, "write" to it.isWritePermission)
                    },
                )
                "releaseDirectory" -> {
                    try {
                        contentResolver.releasePersistableUriPermission(
                            Uri.parse(call.argument<String>("uri")),
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                        )
                        result.success(true)
                    } catch (e: SecurityException) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }

        val emulatorLauncher = EmulatorLauncher(this)
        MethodChannel(messenger, "gamebox/emulator").setMethodCallHandler { call, result ->
            when (call.method) {
                "playerStatus" -> Background.run(result) {
                    com.gamebox.console.player.PlayerStatus.read(applicationContext)
                }
                "playerCrashReport" -> Background.run(result) {
                    com.gamebox.console.player.PlayerStatus.crashReport(applicationContext)
                }
                "coreOptions" -> result.success(
                    com.gamebox.console.player.CoreOptions.load(applicationContext, call.argument<String>("core") ?: ""),
                )
                "resetCoreOptions" -> result.success(
                    com.gamebox.console.player.CoreOptions.reset(applicationContext, call.argument<String>("core") ?: ""),
                )
                "closePlayer" -> {
                    // The player runs in its own process; ask it to close.
                    sendBroadcast(
                        android.content.Intent(com.gamebox.console.player.PlayerStatus.ACTION_CLOSE)
                            .setPackage(packageName),
                    )
                    result.success(true)
                }
                "launch" -> {
                    @Suppress("UNCHECKED_CAST")
                    val spec = call.arguments as? Map<String, Any?>
                    result.success(if (spec == null) mapOf("ok" to false, "error" to "No spec") else emulatorLauncher.launch(spec))
                }
                "shareableUri" -> result.success(emulatorLauncher.shareableUri(call.argument<String>("path")!!))
                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, "gamebox/controller_events").setStreamHandler(controllers.DeviceEvents())
        EventChannel(messenger, "gamebox/raw_input").setStreamHandler(rawInput)
        EventChannel(messenger, "gamebox/connectivity").setStreamHandler(connectivity)
        EventChannel(messenger, "gamebox/storage_events").setStreamHandler(StorageEvents(applicationContext))
    }

    /** Storage Access Framework folder picker with persisted permission. */
    private fun pickDirectory(result: MethodChannel.Result) {
        if (pendingDirectoryResult != null) {
            result.error("busy", "A folder picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
        )
        try {
            pendingDirectoryResult = result
            startActivityForResult(intent, REQUEST_PICK_DIRECTORY)
        } catch (e: ActivityNotFoundException) {
            pendingDirectoryResult = null
            // Some TV firmwares ship without the DocumentsUI picker.
            result.error("saf_unavailable", "This device has no system folder picker", null)
        }
    }

    /** ACTION_OPEN_DOCUMENT picker; selected files get a persisted read grant. */
    private fun pickDocuments(result: MethodChannel.Result, mimeTypes: Array<String>, multiple: Boolean, request: Int) {
        if (pendingFilesResult != null) {
            result.error("busy", "A file picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(if (mimeTypes.size == 1) mimeTypes[0] else "*/*")
            .putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes)
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        try {
            pendingFilesResult = result
            startActivityForResult(intent, request)
        } catch (e: ActivityNotFoundException) {
            pendingFilesResult = null
            result.error("saf_unavailable", "This device has no system file picker", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_PICK_FILES || requestCode == REQUEST_PICK_IMAGE) {
            val pending = pendingFilesResult ?: return
            pendingFilesResult = null
            if (resultCode != Activity.RESULT_OK || data == null) {
                pending.success(emptyList<String>())
                return
            }
            val uris = ArrayList<Uri>()
            data.clipData?.let { clip -> for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri) }
            if (uris.isEmpty()) data.data?.let { uris.add(it) }
            for (u in uris) {
                try {
                    contentResolver.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                } catch (_: SecurityException) {
                }
            }
            pending.success(uris.map { it.toString() })
            return
        }
        if (requestCode == REQUEST_PICK_DIRECTORY) {
            val pending = pendingDirectoryResult ?: return
            pendingDirectoryResult = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                pending.success(null)
                return
            }
            try {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            } catch (_: SecurityException) {
                try {
                    contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                } catch (_: SecurityException) {
                }
            }
            pending.success(uri.toString())
        }
    }

    /** Pressing HOME while GAMEBOX is the launcher returns to the dashboard. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.hasCategory(Intent.CATEGORY_HOME)) {
            launcherChannel?.invokeMethod("onHomePressed", null)
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        // The test/mapping screens see the physical key; the UI sees the
        // remapped one.
        if (rawInput.isListening) rawInput.onKey(event)
        return super.dispatchKeyEvent(inputConfig.remap(event))
    }

    override fun dispatchGenericMotionEvent(ev: MotionEvent): Boolean {
        if (rawInput.isListening) {
            rawInput.onMotion(ev)
            stickNavigator.release()
        } else if (stickNavigator.onMotion(ev)) {
            return true
        }
        return super.dispatchGenericMotionEvent(ev)
    }

    override fun onPause() {
        stickNavigator.release()
        super.onPause()
    }
}

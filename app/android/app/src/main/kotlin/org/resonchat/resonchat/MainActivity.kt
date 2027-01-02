package org.resonchat.resonchat

import android.app.ActivityManager
import android.app.NotificationManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.MediaStore
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.system.exitProcess

class MainActivity : FlutterActivity() {
    private val callAudio by lazy { CallAudio(this) { method, value ->
        calls?.invokeMethod(method, value)
    } }
    private var calls: MethodChannel? = null
    private var keepaliveChannel: MethodChannel? = null

    private var pendingMigration: Pair<File, MethodChannel.Result>? = null

    @Deprecated("Activity result from the system document picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 0x5243) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val (file, result) = pendingMigration ?: return
        pendingMigration = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(false)
            return
        }
        Thread {
            try {
                require(uri.scheme == "content")
                checkNotNull(contentResolver.openOutputStream(uri, "wt")).use { output ->
                    file.inputStream().use { it.copyTo(output, 256 * 1024) }
                }
                runOnUiThread { result.success(true) }
            } catch (e: Exception) {
                runOnUiThread { result.error("save_failed", e.message, null) }
            }
        }.start()
    }

    private var shares: ShareReceiver? = null
    private var shortcuts: ChatShortcuts? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        shares?.offer(intent)
        if (Build.VERSION.SDK_INT >= 25) shortcuts?.offer(intent)
    }

    private val privacy by lazy { getSharedPreferences("privacy", MODE_PRIVATE) }

    private fun protectScreen(enabled: Boolean) {
        val flag = android.view.WindowManager.LayoutParams.FLAG_SECURE
        if (enabled) window.addFlags(flag) else window.clearFlags(flag)
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        protectScreen(privacy.getBoolean("preventScreenshots", false))
        super.onCreate(savedInstanceState)
    }

    private fun videoCover(file: File, width: Int, height: Int): ByteArray? {
        val reader = MediaMetadataRetriever()
        try {
            file.inputStream().use { reader.setDataSource(it.fd) }
            val frame = if (Build.VERSION.SDK_INT >= 27) {
                reader.getScaledFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, width, height)
            } else {
                reader.getFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            } ?: return null
            try {
                // API 24–26 only provides full frames. Downsample before JPEG encoding.
                val scale = minOf(1.0, width.toDouble() / frame.width, height.toDouble() / frame.height)
                val cover = if (scale >= 1.0) frame else Bitmap.createScaledBitmap(
                    frame, maxOf(1, (frame.width * scale).toInt()),
                    maxOf(1, (frame.height * scale).toInt()), true
                )
                try {
                    val output = ByteArrayOutputStream()
                    if (!cover.compress(Bitmap.CompressFormat.JPEG, 85, output)) return null
                    return output.toByteArray()
                } finally {
                    if (cover !== frame) cover.recycle()
                }
            } finally {
                frame.recycle()
            }
        } finally {
            reader.release()
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        instance = this
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.resonchat.resonchat/video_cover")
            .setMethodCallHandler { call, result ->
                val args = call.arguments as? Map<*, *>
                val path = args?.get("path") as? String
                val width = args?.get("width") as? Int
                val height = args?.get("height") as? Int
                if (call.method != "frame" || path == null ||
                    width == null || width <= 0 || height == null || height <= 0) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                Thread {
                    val bytes = runCatching { videoCover(File(path), width, height) }.getOrNull()
                    runOnUiThread { result.success(bytes) }
                }.start()
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.resonchat.resonchat/migration")
            .setMethodCallHandler { call, result ->
                if (call.method != "save") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    check(pendingMigration == null)
                    val file = File(call.arguments as String).canonicalFile
                    require(file.parentFile?.parentFile == cacheDir.canonicalFile &&
                        file.parentFile?.name?.startsWith("migration-") == true &&
                        file.name.endsWith(".resonbackup"))
                    pendingMigration = file to result
                    startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/octet-stream"
                        putExtra(Intent.EXTRA_TITLE, file.name)
                    }, 0x5243)
                } catch (e: Exception) {
                    if (pendingMigration?.second === result) pendingMigration = null
                    result.error("picker_failed", e.message, null)
                }
            }
        if (Build.VERSION.SDK_INT >= 25) {
            shortcuts = ChatShortcuts(this, flutterEngine.dartExecutor.binaryMessenger).also {
                it.offer(intent)
            }
        }
        shares = ShareReceiver(this, flutterEngine.dartExecutor.binaryMessenger).also {
            it.offer(intent)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.resonchat.resonchat/privacy")
            .setMethodCallHandler { call, result ->
                if (call.method != "preventScreenshots") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                (call.arguments as? Boolean)?.let {
                    protectScreen(it)
                    privacy.edit().putBoolean("preventScreenshots", it).apply()
                }
                result.success(privacy.getBoolean("preventScreenshots", false))
            }
        calls = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.resonchat.resonchat/calls")
        calls?.setMethodCallHandler { call, result ->
            if (ConnectionKeepAliveService.exiting && call.method in listOf("ring", "start")) {
                result.error("exiting", "App is closing", null)
                return@setMethodCallHandler
            }
            val intent = Intent(this, CallForegroundService::class.java)
            val audio = getSystemService(AudioManager::class.java)
            when (call.method) {
                "ring" -> {
                    callAudio.ring()
                    result.success(null)
                }
                "stopRing" -> {
                    callAudio.stopRing()
                    result.success(null)
                }
                "resumeAudio" -> result.success(callAudio.resume())
                "start" -> {
                    if (!callAudio.start()) {
                        result.error("focus", "Audio in use", null)
                        return@setMethodCallHandler
                    }
                    try {
                        if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent) else startService(intent)
                        result.success(null)
                    } catch (e: RuntimeException) {
                        callAudio.stop()
                        result.error("service", e.message, null)
                    }
                }
                // Route only to devices Android already exposes for communication.
                // No pairing, Bluetooth discovery or device-address access.
                "outputs" -> {
                    if (Build.VERSION.SDK_INT >= 31) {
                        result.success(audio.availableCommunicationDevices.map {
                            mapOf("id" to it.id, "name" to it.productName.toString(), "type" to it.type)
                        })
                    } else {
                        result.success(null)
                    }
                }
                "route" -> {
                    if (Build.VERSION.SDK_INT >= 31) {
                        val device = audio.availableCommunicationDevices.firstOrNull {
                            it.id == call.arguments as? Int
                        }
                        result.success(device != null && audio.setCommunicationDevice(device))
                    } else {
                        result.success(false)
                    }
                }
                "stop" -> {
                    callAudio.stop()
                    stopService(intent)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "org.resonchat.resonchat/audio",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "isMicrophoneMute" -> {
                    val am = getSystemService(AUDIO_SERVICE) as AudioManager
                    result.success(am.isMicrophoneMute)
                }
                else -> result.notImplemented()
            }
        }
        keepaliveChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "org.resonchat.resonchat/keepalive",
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        ConnectionKeepAliveService.start(
                            this,
                            call.argument<Number>("enabledAccounts")?.toInt(),
                            call.argument<Number>("connectedAccounts")?.toInt(),
                        )
                        result.success(null)
                    }
                    "updateStatus" -> {
                        val enabled =
                            call.argument<Number>("enabledAccounts")?.toInt()
                        val connected =
                            call.argument<Number>("connectedAccounts")?.toInt()
                        if (enabled != null && connected != null) {
                            ConnectionKeepAliveService.updateStatus(enabled, connected)
                        }
                        result.success(null)
                    }
                    "notificationAccess" -> result.success(notificationAccess())
                    "openNotificationSettings" -> result.success(
                        openNotificationSettings(call.argument<Boolean>("connection") == true),
                    )
                    "stop" -> {
                        ConnectionKeepAliveService.stop(this)
                        result.success(null)
                    }
                    "isIgnoringBatteryOptimizations" -> {
                        result.success(isIgnoringBatteryOptimizations())
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        result.success(requestIgnoreBatteryOptimizations())
                    }
                    "scheduleWake" -> {
                        val millis = (call.argument<Number>("millis") ?: 1000).toLong()
                        val requestCode = call.argument<Int>("requestCode") ?: 0
                        ConnectionWakeReceiver.schedule(this, millis, requestCode)
                        result.success(null)
                    }
                    "cancelWake" -> {
                        val requestCode = call.argument<Int>("requestCode") ?: 0
                        ConnectionWakeReceiver.cancel(this, requestCode)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        val offlineTranslator = OfflineTranslator(this)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "org.resonchat.resonchat/offline_translator",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "translate" -> {
                    val text = call.argument<String>("text")
                    if (text.isNullOrEmpty()) {
                        result.error("bad_args", "text is required", null)
                    } else {
                        offlineTranslator.translate(
                            text,
                            call.argument<String>("from") ?: "",
                            call.argument<String>("to") ?: "",
                            result,
                        )
                    }
                }
                else -> result.notImplemented()
            }
        }
        if (BuildConfig.DEBUG) registerDeveloperLogs(flutterEngine)
    }

    private fun registerDeveloperLogs(flutterEngine: FlutterEngine) {
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "org.resonchat.resonchat/logs",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "saveToDownloads" -> {
                    val name = call.argument<String>("name")
                    val bytes = call.argument<ByteArray>("bytes")
                    if (name == null || bytes == null) {
                        result.error("bad_args", "name and bytes are required", null)
                    } else {
                        try {
                            result.success(saveToDownloads(name, bytes))
                        } catch (e: Exception) {
                            result.error("save_failed", e.message, null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun notificationAccess(): Map<String, Boolean?> {
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val enabled = manager.areNotificationsEnabled()
        val connectionEnabled = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.getNotificationChannel(ConnectionKeepAliveService.CHANNEL_ID)?.let {
                it.importance != NotificationManager.IMPORTANCE_NONE
            }
        } else null
        // Also respect denials from versions that prompted on incoming messages.
        val canRequest = !enabled && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            !shouldShowRequestPermissionRationale(android.Manifest.permission.POST_NOTIFICATIONS)
        val posted = enabled && connectionEnabled != false && manager.activeNotifications.any {
            it.id == ConnectionKeepAliveService.NOTIFICATION_ID && it.tag == null
        }
        return mapOf(
            "enabled" to enabled,
            "connectionEnabled" to connectionEnabled,
            "canRequest" to canRequest,
            "posted" to posted,
        )
    }

    private fun openNotificationSettings(connection: Boolean): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val action = if (connection) {
                Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS
            } else {
                Settings.ACTION_APP_NOTIFICATION_SETTINGS
            }
            val intent = Intent(action).putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            if (connection) {
                intent.putExtra(Settings.EXTRA_CHANNEL_ID, ConnectionKeepAliveService.CHANNEL_ID)
            }
            if (runCatching { startActivity(intent) }.isSuccess) return true
        }
        return runCatching {
            val packageUri = Uri.parse("package:$packageName")
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri))
        }.isSuccess
    }

    private fun isIgnoringBatteryOptimizations(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val pm = getSystemService(POWER_SERVICE) as PowerManager
        return pm.isIgnoringBatteryOptimizations(packageName)
    }

    /** Opens the system allow-list dialog when not already exempt. */
    private fun requestIgnoreBatteryOptimizations(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        if (isIgnoringBatteryOptimizations()) return true
        val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
            data = Uri.parse("package:$packageName")
        }
        startActivity(intent)
        return false
    }

    companion object {
        // The keepalive can outlive its Activity. Never launch a new one to exit.
        fun exitFromNotification(context: Context) {
            val host = instance
            val handler = Handler(Looper.getMainLooper())
            val finish = Runnable {
                runCatching { context.getSystemService(NotificationManager::class.java).cancelAll() }
                runCatching {
                    context.getSystemService(ActivityManager::class.java).appTasks.forEach {
                        it.finishAndRemoveTask()
                    }
                }
                // Explicit user exit only, after stopping both services and draining Dart.
                exitProcess(0)
            }
            // A detached or unresponsive engine must not strand the process.
            handler.postDelayed(finish, 5_000L)
            fun complete() {
                handler.removeCallbacks(finish)
                handler.post(finish)
            }
            runCatching { ConnectionWakeReceiver.cancelAll(context) }
            runCatching { host?.callAudio?.stop() }
            context.stopService(Intent(context, CallForegroundService::class.java))
            val channel = host?.keepaliveChannel ?: return complete()
            channel.invokeMethod("onExit", null, object : MethodChannel.Result {
                override fun success(result: Any?) = complete()
                override fun error(code: String, message: String?, details: Any?) = complete()
                override fun notImplemented() = complete()
            })
        }

        fun callAction(action: String) {
            instance?.calls?.invokeMethod(action, null)
        }
        @Volatile private var instance: MainActivity? = null

        fun notifyConnectionWake(requestCode: Int) {
            instance?.keepaliveChannel?.invokeMethod(
                "onWake",
                mapOf("requestCode" to requestCode),
            )
        }
    }

    override fun onDestroy() {
        pendingMigration?.second?.success(false)
        pendingMigration = null
        shares?.close()
        if (Build.VERSION.SDK_INT >= 25) shortcuts?.close()
        callAudio.stop()
        // Only drop counts when this host actually owns and destroys the
        // FlutterEngine. A cached or host-provided engine can outlive the
        // Activity, so its live connection counts must remain valid.
        if (shouldDestroyEngineWithHost()) {
            ConnectionKeepAliveService.clearStatus()
        }
        if (instance === this) {
            stopService(Intent(this, CallForegroundService::class.java))
            instance = null
        }
        super.onDestroy()
    }

    /**
     * Writes [bytes] into the public Downloads collection.
     *
     * MediaStore is the only way to reach Downloads on Android 10+ without a
     * storage permission, and this app requests none on purpose (see the
     * `tools:node="remove"` block in AndroidManifest.xml). Before 10 there is
     * no Downloads collection and no permission to write the legacy
     * directory, so this reports nothing saved rather than pretending.
     *
     * Returns a human-readable location, or null when unsupported.
     */
    private fun saveToDownloads(name: String, bytes: ByteArray): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val relative = "${Environment.DIRECTORY_DOWNLOADS}/resonchat"
        val values =
            ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, "text/plain")
                put(MediaStore.Downloads.RELATIVE_PATH, relative)
                // A half-written log must not be visible to a file manager or
                // a share sheet picking up the folder.
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
        val collection = MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val uri = contentResolver.insert(collection, values) ?: return null
        try {
            contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
        } finally {
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
        }
        return "$relative/$name"
    }
}

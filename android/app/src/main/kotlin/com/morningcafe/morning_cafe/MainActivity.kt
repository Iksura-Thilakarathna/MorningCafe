package com.morningcafe.morning_cafe

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.SoundPool
import android.net.Uri
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val CHANNEL = "com.morningcafe.morning_cafe/notifications"
        private const val FEEDBACK_CHANNEL = "com.morningcafe.morning_cafe/feedback"
        private const val BACKUP_CHANNEL = "com.morningcafe.morning_cafe/backup_files"
        private const val LOW_STOCK_CHANNEL_ID = "low_stock_alerts"
        private const val REQ_POST_NOTIFICATIONS = 1001
        private const val REQ_CREATE_BACKUP_DOC = 2001
        private const val REQ_OPEN_BACKUP_DOC = 2002
    }

    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingExportContent: String? = null
    private var pendingImportResult: MethodChannel.Result? = null
    private var soundPool: SoundPool? = null
    private val loadedSounds = mutableMapOf<String, Int>()
    private val readySoundIds = mutableSetOf<Int>()
    private val pendingPlays = mutableMapOf<Int, Float>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        createNotificationChannel()
        initSoundPool()

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestPermission" -> handleRequestPermission(result)
                    "showLowStockNotification" -> {
                        val id = call.argument<Int>("id") ?: 101
                        val title = call.argument<String>("title") ?: "Low Stock Alert"
                        val body = call.argument<String>("body") ?: ""
                        val bigText = call.argument<String>("bigText") ?: body
                        val shown = showLowStockNotification(id, title, body, bigText)
                        result.success(shown)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FEEDBACK_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "playSound" -> {
                        val sound = call.argument<String>("sound") ?: ""
                        val volume = (call.argument<Double>("volume") ?: 0.85).toFloat()
                        result.success(playUiSound(sound, volume))
                    }
                    "triggerHaptic" -> {
                        val pattern = call.argument<String>("pattern") ?: "tap"
                        result.success(triggerHapticPattern(pattern))
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BACKUP_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "exportBackupFile" -> {
                        val fileName = call.argument<String>("fileName") ?: "morning_cafe_backup.json"
                        val content = call.argument<String>("content") ?: ""
                        launchExportBackupPicker(fileName, content, result)
                    }
                    "importBackupFile" -> {
                        launchImportBackupPicker(result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun launchExportBackupPicker(fileName: String, content: String, result: MethodChannel.Result) {
        if (pendingExportResult != null) {
            result.error("BUSY", "Another export picker is already open", null)
            return
        }
        pendingExportResult = result
        pendingExportContent = content
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/json"
            putExtra(Intent.EXTRA_TITLE, fileName)
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_CREATE_BACKUP_DOC)
        } catch (e: Exception) {
            pendingExportResult = null
            pendingExportContent = null
            result.error("EXPORT_LAUNCH_FAILED", e.message, null)
        }
    }

    private fun launchImportBackupPicker(result: MethodChannel.Result) {
        if (pendingImportResult != null) {
            result.error("BUSY", "Another file picker is already open", null)
            return
        }
        pendingImportResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf("application/json", "text/plain", "application/octet-stream")
            )
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_OPEN_BACKUP_DOC)
        } catch (e: Exception) {
            pendingImportResult = null
            result.error("IMPORT_LAUNCH_FAILED", e.message, null)
        }
    }

    private fun resolveDisplayName(uri: Uri): String {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) {
                    val name = cursor.getString(idx)
                    if (!name.isNullOrBlank()) return name
                }
            }
        }
        return uri.lastPathSegment ?: "morning_cafe_backup.json"
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode == REQ_CREATE_BACKUP_DOC) {
            val res = pendingExportResult
            val content = pendingExportContent
            pendingExportResult = null
            pendingExportContent = null
            if (res == null) return

            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null || content == null) {
                res.success(mapOf("saved" to false))
                return
            }
            try {
                contentResolver.openOutputStream(uri)?.use { out ->
                    out.write(content.toByteArray(Charsets.UTF_8))
                    out.flush()
                } ?: throw IllegalStateException("Could not open destination file for writing")
                res.success(mapOf("saved" to true, "fileName" to resolveDisplayName(uri)))
            } catch (e: Exception) {
                res.error("EXPORT_WRITE_FAILED", e.message, null)
            }
            return
        }

        if (requestCode == REQ_OPEN_BACKUP_DOC) {
            val res = pendingImportResult
            pendingImportResult = null
            if (res == null) return

            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                res.success(mapOf("picked" to false))
                return
            }
            try {
                val content = contentResolver.openInputStream(uri)?.use { input ->
                    input.bufferedReader(Charsets.UTF_8).readText()
                } ?: throw IllegalStateException("Could not open selected backup file")
                res.success(
                    mapOf(
                        "picked" to true,
                        "fileName" to resolveDisplayName(uri),
                        "content" to content
                    )
                )
            } catch (e: Exception) {
                res.error("IMPORT_READ_FAILED", e.message, null)
            }
        }
    }

    private fun initSoundPool() {
        soundPool?.release()
        loadedSounds.clear()
        readySoundIds.clear()
        pendingPlays.clear()

        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        val pool = SoundPool.Builder()
            .setMaxStreams(6)
            .setAudioAttributes(attrs)
            .build()

        pool.setOnLoadCompleteListener { loadedPool, sampleId, status ->
            if (status == 0) {
                readySoundIds.add(sampleId)
                val queuedVol = pendingPlays.remove(sampleId)
                if (queuedVol != null) {
                    loadedPool.play(sampleId, queuedVol, queuedVol, 2, 0, 1.0f)
                }
            }
        }

        val rawMap = linkedMapOf(
            "login_success" to R.raw.sfx_login_success,
            "key_tap" to R.raw.sfx_key_tap,
            "sale_success" to R.raw.sfx_sale_success,
            "stock_added" to R.raw.sfx_stock_added,
            "action_success" to R.raw.sfx_action_success,
            "alert_warning" to R.raw.sfx_alert_warning
        )
        for ((key, resId) in rawMap) {
            loadedSounds[key] = pool.load(this, resId, 1)
        }
        soundPool = pool
    }

    private fun playUiSound(soundKey: String, volume: Float): Boolean {
        val pool = soundPool ?: return false
        val soundId = loadedSounds[soundKey] ?: return false
        val clamped = volume.coerceIn(0.05f, 1.0f)
        if (!readySoundIds.contains(soundId)) {
            pendingPlays[soundId] = clamped
            return true
        }
        val priority = if (soundKey == "key_tap") 0 else 2
        val streamId = pool.play(soundId, clamped, clamped, priority, 0, 1.0f)
        return streamId != 0
    }

    @Suppress("DEPRECATION")
    private fun getVibrator(): Vibrator? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            manager?.defaultVibrator
        } else {
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    @Suppress("DEPRECATION")
    private fun triggerHapticPattern(pattern: String): Boolean {
        val vibrator = getVibrator() ?: return false
        if (!vibrator.hasVibrator()) return false

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val effect = when (pattern) {
                "tap" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    VibrationEffect.createPredefined(VibrationEffect.EFFECT_TICK)
                } else {
                    VibrationEffect.createOneShot(14, 90)
                }
                "confirm" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    VibrationEffect.createPredefined(VibrationEffect.EFFECT_CLICK)
                } else {
                    VibrationEffect.createOneShot(24, 150)
                }
                "double_pulse" -> VibrationEffect.createWaveform(
                    longArrayOf(0, 28, 55, 44),
                    intArrayOf(0, 170, 0, 235),
                    -1
                )
                "stock" -> VibrationEffect.createWaveform(
                    longArrayOf(0, 22, 45, 32),
                    intArrayOf(0, 150, 0, 210),
                    -1
                )
                "warning" -> VibrationEffect.createWaveform(
                    longArrayOf(0, 38, 55, 45, 55, 55),
                    intArrayOf(0, 190, 0, 210, 0, 235),
                    -1
                )
                else -> VibrationEffect.createOneShot(18, 120)
            }
            vibrator.vibrate(effect)
        } else {
            val timings = when (pattern) {
                "tap" -> longArrayOf(0, 14)
                "confirm" -> longArrayOf(0, 24)
                "double_pulse" -> longArrayOf(0, 28, 55, 44)
                "stock" -> longArrayOf(0, 22, 45, 32)
                "warning" -> longArrayOf(0, 38, 55, 45, 55, 55)
                else -> longArrayOf(0, 18)
            }
            vibrator.vibrate(timings, -1)
        }
        return true
    }

    override fun onDestroy() {
        soundPool?.release()
        soundPool = null
        loadedSounds.clear()
        readySoundIds.clear()
        pendingPlays.clear()
        super.onDestroy()
    }

    private fun handleRequestPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return
        }
        val granted = checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        if (granted) {
            result.success(true)
            return
        }
        pendingPermissionResult = result
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_POST_NOTIFICATIONS)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_POST_NOTIFICATIONS) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val existing = manager.getNotificationChannel(LOW_STOCK_CHANNEL_ID)
            if (existing == null) {
                val channel = NotificationChannel(
                    LOW_STOCK_CHANNEL_ID,
                    "Low Stock Alerts",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Pop-up alerts when ingredient stock falls below minimum levels"
                    enableVibration(true)
                    enableLights(true)
                }
                manager.createNotificationChannel(channel)
            }
        }
    }

    private fun showLowStockNotification(
        id: Int,
        title: String,
        body: String,
        bigText: String
    ): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
            if (!granted) return false
        }

        createNotificationChannel()
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pendingIntent = PendingIntent.getActivity(this, 0, launchIntent, pendingFlags)

        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, LOW_STOCK_CHANNEL_ID)
        } else {
            Notification.Builder(this).setPriority(Notification.PRIORITY_HIGH)
        }

        @Suppress("DEPRECATION")
        val notification = builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(bigText))
            .setDefaults(Notification.DEFAULT_ALL)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()

        manager.notify(id, notification)
        return true
    }
}

package com.chuniport.chuniport_mobile

import android.app.Activity
import android.content.Intent
import android.content.pm.ActivityInfo
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.view.Display
import android.view.InputDevice
import android.view.MotionEvent
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.abs

class MainActivity : FlutterActivity() {
    companion object {
        private const val ANDROID_FILE_PICKER_CHANNEL = "chuniport/android_file_picker"
        private const val METHOD_PICK_CHUPACK = "pickChupackToExternalDir"
        private const val REQUEST_CODE_PICK_CHUPACK = 46021
        private const val EXTERNAL_PACKS_SUBDIR = "ChuniMatePacks"
        private const val STREAM_BUFFER_BYTES = 4 * 1024 * 1024 // 4 MiB constant-memory buffer
    }

    private val filePickerExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private var pendingPickResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            ANDROID_FILE_PICKER_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                METHOD_PICK_CHUPACK -> launchChupackDocumentPicker(result)
                else -> result.notImplemented()
            }
        }
    }

    private fun launchChupackDocumentPicker(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error(
                "PICK_IN_PROGRESS",
                "A file pick operation is already in progress.",
                null,
            )
            return
        }

        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }

        pendingPickResult = result
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQUEST_CODE_PICK_CHUPACK)
        } catch (t: Throwable) {
            val callback = pendingPickResult
            pendingPickResult = null
            callback?.error(
                "PICKER_LAUNCH_FAILED",
                t.message ?: "Unable to launch system document picker",
                null,
            )
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_CODE_PICK_CHUPACK) {
            return
        }

        val callback = pendingPickResult
        pendingPickResult = null
        if (callback == null) {
            return
        }

        val uri: Uri? = if (resultCode == Activity.RESULT_OK) data?.data else null
        if (uri == null) {
            callback.success(null)
            return
        }

        filePickerExecutor.execute {
            stagePickedChupackToExternalDir(uri, callback)
        }
    }

    private fun stagePickedChupackToExternalDir(
        uri: Uri,
        callback: MethodChannel.Result,
    ) {
        var tmpFile: File? = null
        try {
            val meta = queryOpenableMetadata(uri)
            val safeFileName = sanitizeChupackFileName(meta.first)
            val expectedSize = meta.second

            if (!safeFileName.lowercase(Locale.ROOT).endsWith(".chupack")) {
                runOnUiThread {
                    callback.error(
                        "INVALID_CHUPACK",
                        "Selected file is not a .chupack archive: $safeFileName",
                        null,
                    )
                }
                return
            }

            val baseDir = getExternalFilesDir(null) ?: filesDir
            val dstDir = File(baseDir, EXTERNAL_PACKS_SUBDIR)
            if (!dstDir.exists() && !dstDir.mkdirs()) {
                throw IOException("Failed to create external pack directory: ${dstDir.absolutePath}")
            }

            val dstFile = File(dstDir, safeFileName)
            // Zero-copy fast path: exact same file already staged in ChuniMatePacks.
            if (expectedSize > 0L &&
                dstFile.exists() &&
                dstFile.isFile &&
                dstFile.length() == expectedSize
            ) {
                runOnUiThread { callback.success(dstFile.absolutePath) }
                return
            }

            val staging = File(dstDir, "$safeFileName.tmp")
            tmpFile = staging
            if (staging.exists()) {
                staging.delete()
            }

            val inputStream = contentResolver.openInputStream(uri)
                ?: throw IOException("Unable to open input stream for selected document")

            inputStream.use { input ->
                FileOutputStream(staging).use { output ->
                    val buffer = ByteArray(STREAM_BUFFER_BYTES)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        output.write(buffer, 0, read)
                    }
                    output.flush()
                }
            }

            if (dstFile.exists() && !dstFile.delete()) {
                throw IOException("Failed to replace existing file: ${dstFile.absolutePath}")
            }
            if (!staging.renameTo(dstFile)) {
                throw IOException("Failed to move staged file into place: ${dstFile.absolutePath}")
            }
            tmpFile = null

            runOnUiThread { callback.success(dstFile.absolutePath) }
        } catch (t: Throwable) {
            try {
                tmpFile?.takeIf { it.exists() }?.delete()
            } catch (_: Throwable) {
            }
            runOnUiThread {
                callback.error(
                    "PICK_STAGE_FAILED",
                    t.message ?: t.javaClass.simpleName,
                    null,
                )
            }
        }
    }

    private fun queryOpenableMetadata(uri: Uri): Pair<String?, Long> {
        var displayName: String? = null
        var size = -1L
        try {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (nameIdx >= 0 && !cursor.isNull(nameIdx)) {
                        displayName = cursor.getString(nameIdx)
                    }
                    val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                        size = cursor.getLong(sizeIdx)
                    }
                }
            }
        } catch (_: Throwable) {
        }
        if (displayName.isNullOrBlank()) {
            displayName = uri.lastPathSegment?.substringAfterLast('/')
        }
        return Pair(displayName, size)
    }

    private fun sanitizeChupackFileName(rawName: String?): String {
        val cleaned = rawName
            ?.replace('\\', '/')
            ?.substringAfterLast('/')
            ?.replace("\u0000", "")
            ?.trim()
            ?.trimStart('.')
            .orEmpty()
        return if (cleaned.isEmpty() || cleaned == "." || cleaned == "..") {
            "imported_pack.chupack"
        } else {
            cleaned
        }
    }

    override fun onDestroy() {
        val callback = pendingPickResult
        pendingPickResult = null
        callback?.success(null)
        filePickerExecutor.shutdownNow()
        super.onDestroy()
    }
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Force sensor landscape for the 16-track rhythm gameplay layout.
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE

        // Keep the display awake during active play and calibration.
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        // Extend rendering cleanly into display cutouts / notches.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val attrs = window.attributes
            attrs.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            window.attributes = attrs
        }

        applyImmersiveFullscreen()
        configurePreferredRefreshRate()
        configureLowLatencyTouch()
    }

    override fun onResume() {
        super.onResume()
        applyImmersiveFullscreen()
        configurePreferredRefreshRate()
        configureLowLatencyTouch()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applyImmersiveFullscreen()
            configurePreferredRefreshRate()
        }
    }

    override fun dispatchTouchEvent(ev: MotionEvent?): Boolean {
        if (ev != null) {
            val action = ev.actionMasked
            if (action == MotionEvent.ACTION_DOWN || action == MotionEvent.ACTION_POINTER_DOWN) {
                window.decorView.requestUnbufferedDispatch(ev)
            }
        }
        return super.dispatchTouchEvent(ev)
    }

    private fun configureLowLatencyTouch() {
        val decorView = window.decorView
        decorView.isHapticFeedbackEnabled = false
        decorView.isSoundEffectsEnabled = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            decorView.requestUnbufferedDispatch(InputDevice.SOURCE_CLASS_POINTER)
        }
    }

    private fun applyImmersiveFullscreen() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) {
                @Suppress("DEPRECATION")
                window.setDecorFitsSystemWindows(false)
            }
            window.insetsController?.let { controller ->
                controller.hide(
                    WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars()
                )
                controller.systemBarsBehavior =
                    WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = (
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                    or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                    or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                    or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                    or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                    or View.SYSTEM_UI_FLAG_FULLSCREEN
            )
        }
    }

    private fun configurePreferredRefreshRate() {
        val activeDisplay: Display? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay
        }
        if (activeDisplay == null) {
            return
        }

        val supportedModes = activeDisplay.supportedModes
        if (supportedModes.isNullOrEmpty()) {
            return
        }

        val currentMode = activeDisplay.mode
        val sameResolutionModes = supportedModes.filter { mode ->
            mode.physicalWidth == currentMode.physicalWidth &&
                mode.physicalHeight == currentMode.physicalHeight
        }.ifEmpty { supportedModes.toList() }

        // Prefer a 120Hz display mode when available; otherwise lock the highest supported rate.
        val mode120Hz = sameResolutionModes
            .filter { it.refreshRate in 118.0f..122.0f }
            .minByOrNull { abs(it.refreshRate - 120.0f) }

        val targetMode = mode120Hz ?: sameResolutionModes.maxByOrNull { it.refreshRate } ?: return

        val attrs = window.attributes
        if (attrs.preferredDisplayModeId != targetMode.modeId ||
            attrs.preferredRefreshRate != targetMode.refreshRate
        ) {
            attrs.preferredDisplayModeId = targetMode.modeId
            attrs.preferredRefreshRate = targetMode.refreshRate
            window.attributes = attrs
        }
    }
}

package com.chuniport.chuniport_mobile

import android.annotation.TargetApi
import android.app.Activity
import android.content.Intent
import android.content.pm.ActivityInfo
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PerformanceHintManager
import android.os.Process
import android.provider.OpenableColumns
import android.view.Display
import android.view.InputDevice
import android.view.MotionEvent
import android.view.Surface
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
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

        private const val ANDROID_DISPLAY_PERF_CHANNEL = "chuniport/android_display_perf"
        private const val METHOD_SET_GAMEPLAY_ACTIVE = "setGameplayActive"
        private const val REFRESH_POLICY_PREFER_120 = "prefer_120"
        private const val REFRESH_POLICY_MAX_REFRESH = "max_refresh"
        private const val ADPF_TARGET_DURATION_NS_120HZ = 8_333_333L
    }

    private val filePickerExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private var pendingPickResult: MethodChannel.Result? = null

    private var isGameplayActive: Boolean = false
    private var refreshPolicy: String = REFRESH_POLICY_PREFER_120
    private var adpfHintSession: Any? = null
    private var adpfTargetDurationNs: Long = 0L

    private val decorLayoutChangeListener =
        View.OnLayoutChangeListener { _, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
            if (isGameplayActive &&
                (left != oldLeft || top != oldTop || right != oldRight || bottom != oldBottom)
            ) {
                updateSystemGestureExclusionRects(active = true)
            }
        }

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

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            ANDROID_DISPLAY_PERF_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                METHOD_SET_GAMEPLAY_ACTIVE -> {
                    val active = call.argument<Boolean>("active") ?: false
                    val policy = call.argument<String>("refreshPolicy")
                    setGameplayActive(active, policy)
                    result.success(null)
                }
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
        try {
            window.decorView.removeOnLayoutChangeListener(decorLayoutChangeListener)
        } catch (_: Throwable) {
        }
        closeAdpfHintSession()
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

        window.decorView.addOnLayoutChangeListener(decorLayoutChangeListener)

        applyImmersiveFullscreen()
        configureLowLatencyTouch()
        // Default on startup (menus/title/song select): adaptive refresh, no edge exclusion, no ADPF.
        isGameplayActive = false
        applyDisplayPerfState()
    }

    override fun onResume() {
        super.onResume()
        applyImmersiveFullscreen()
        configureLowLatencyTouch()
        applyDisplayPerfState()
    }

    override fun onPause() {
        // Release ADPF hint session and adaptive display constraints while paused/backgrounded.
        closeAdpfHintSession()
        updateSystemGestureExclusionRects(active = false)
        restoreAdaptiveRefreshRate()
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applyImmersiveFullscreen()
            if (isGameplayActive) {
                applyDisplayPerfState()
            }
        }
    }

    private fun setGameplayActive(active: Boolean, policy: String?) {
        isGameplayActive = active
        refreshPolicy = if (policy == REFRESH_POLICY_MAX_REFRESH) {
            REFRESH_POLICY_MAX_REFRESH
        } else {
            REFRESH_POLICY_PREFER_120
        }
        applyDisplayPerfState()
    }

    private fun applyDisplayPerfState() {
        if (isGameplayActive) {
            updateSystemGestureExclusionRects(active = true)
            window.decorView.post {
                if (isGameplayActive) {
                    updateSystemGestureExclusionRects(active = true)
                }
            }
            val selectedRate = configurePreferredRefreshRate(refreshPolicy)
            applySurfaceFrameRateHint(selectedRate)
            window.decorView.post {
                if (isGameplayActive) {
                    applySurfaceFrameRateHint(selectedRate)
                }
            }
            acquireAdpfHintSession(selectedRate)
        } else {
            updateSystemGestureExclusionRects(active = false)
            restoreAdaptiveRefreshRate()
            closeAdpfHintSession()
        }
    }

    private fun updateSystemGestureExclusionRects(active: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val decorView = window?.decorView ?: return
        if (active) {
            GestureExclusionHelper.applyGameplayEdgeExclusion(decorView)
        } else {
            GestureExclusionHelper.clear(decorView)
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

    private fun configurePreferredRefreshRate(policy: String): Float {
        val activeDisplay: Display? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay
        }
        if (activeDisplay == null) {
            return 120.0f
        }

        val supportedModes = activeDisplay.supportedModes
        if (supportedModes.isNullOrEmpty()) {
            return activeDisplay.refreshRate.takeIf { it > 0f } ?: 120.0f
        }

        val currentMode = activeDisplay.mode
        val sameResolutionModes = supportedModes.filter { mode ->
            mode.physicalWidth == currentMode.physicalWidth &&
                mode.physicalHeight == currentMode.physicalHeight
        }.ifEmpty { supportedModes.toList() }

        val targetMode = if (policy == REFRESH_POLICY_MAX_REFRESH) {
            sameResolutionModes.maxByOrNull { it.refreshRate }
        } else {
            // Default policy ("prefer_120"): prefer 118..122Hz; if unavailable on
            // 144Hz/165Hz panels, pick 90..144Hz closest to 120Hz before falling back
            // to the highest available mode.
            val exact120 = sameResolutionModes
                .filter { it.refreshRate in 118.0f..122.0f }
                .minByOrNull { abs(it.refreshRate - 120.0f) }
            exact120
                ?: sameResolutionModes
                    .filter { it.refreshRate in 90.0f..144.0f }
                    .minByOrNull { abs(it.refreshRate - 120.0f) }
                ?: sameResolutionModes.maxByOrNull { it.refreshRate }
        } ?: return activeDisplay.refreshRate.takeIf { it > 0f } ?: 120.0f

        val attrs = window.attributes
        if (attrs.preferredDisplayModeId != targetMode.modeId ||
            attrs.preferredRefreshRate != targetMode.refreshRate
        ) {
            attrs.preferredDisplayModeId = targetMode.modeId
            attrs.preferredRefreshRate = targetMode.refreshRate
            window.attributes = attrs
        }
        return targetMode.refreshRate
    }

    private fun restoreAdaptiveRefreshRate() {
        try {
            val attrs = window.attributes
            if (attrs.preferredDisplayModeId != 0 || attrs.preferredRefreshRate != 0f) {
                attrs.preferredDisplayModeId = 0
                attrs.preferredRefreshRate = 0f
                window.attributes = attrs
            }
        } catch (_: Throwable) {
        }
        applySurfaceFrameRateHint(0f)
    }

    private fun applySurfaceFrameRateHint(frameRateHz: Float) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        try {
            val contentRoot = findViewById<View>(android.R.id.content) ?: window?.decorView
            val surface = findValidFlutterSurface(contentRoot) ?: return
            SurfaceFrameRateHelper.setFrameRate(surface, frameRateHz)
        } catch (_: Throwable) {
        }
    }

    private fun findValidFlutterSurface(root: View?): Surface? {
        if (root == null) return null
        if (root is SurfaceView) {
            val surface = root.holder?.surface
            if (surface != null && surface.isValid) {
                return surface
            }
        }
        if (root is ViewGroup) {
            for (i in 0 until root.childCount) {
                val found = findValidFlutterSurface(root.getChildAt(i))
                if (found != null) return found
            }
        }
        return null
    }

    private fun acquireAdpfHintSession(targetRefreshRateHz: Float) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        val targetDurationNs = if (targetRefreshRateHz > 122.0f) {
            (1_000_000_000.0 / targetRefreshRateHz.toDouble()).toLong().coerceAtLeast(4_000_000L)
        } else {
            ADPF_TARGET_DURATION_NS_120HZ
        }
        if (adpfHintSession != null && adpfTargetDurationNs == targetDurationNs) {
            return
        }
        closeAdpfHintSession()
        val session = AdpfHintHelper.createSession(this, targetDurationNs)
        if (session != null) {
            adpfHintSession = session
            adpfTargetDurationNs = targetDurationNs
        }
    }

    private fun closeAdpfHintSession() {
        val current = adpfHintSession ?: return
        adpfHintSession = null
        adpfTargetDurationNs = 0L
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            AdpfHintHelper.closeSession(current)
        }
    }

    @TargetApi(Build.VERSION_CODES.Q)
    private object GestureExclusionHelper {
        private const val EDGE_EXCLUSION_WIDTH_DP = 40f
        private const val BOTTOM_EXCLUSION_HEIGHT_DP = 200f

        fun applyGameplayEdgeExclusion(decorView: View) {
            try {
                val width = decorView.width
                val height = decorView.height
                if (width <= 0 || height <= 0) return

                val density = decorView.resources.displayMetrics.density
                val edgeWidthPx = (EDGE_EXCLUSION_WIDTH_DP * density + 0.5f)
                    .toInt()
                    .coerceIn(1, (width / 2).coerceAtLeast(1))
                // Floor to stay strictly within Android's 200dp per-edge limit; anchor to
                // bottom so Ground Slider lanes 1 & 16 are protected from edge-back gestures.
                val maxHeightPx = (BOTTOM_EXCLUSION_HEIGHT_DP * density)
                    .toInt()
                    .coerceAtLeast(1)
                val top = (height - maxHeightPx).coerceAtLeast(0)

                val leftRect = Rect(0, top, edgeWidthPx, height)
                val rightLeft = (width - edgeWidthPx).coerceAtLeast(edgeWidthPx)
                val rightRect = Rect(rightLeft, top, width, height)
                decorView.systemGestureExclusionRects = listOf(leftRect, rightRect)
            } catch (_: Throwable) {
            }
        }

        fun clear(decorView: View) {
            try {
                decorView.systemGestureExclusionRects = emptyList()
            } catch (_: Throwable) {
            }
        }
    }

    @TargetApi(Build.VERSION_CODES.R)
    private object SurfaceFrameRateHelper {
        fun setFrameRate(surface: Surface, frameRateHz: Float) {
            try {
                if (!surface.isValid) return
                if (frameRateHz > 0f) {
                    surface.setFrameRate(
                        frameRateHz,
                        Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE,
                    )
                } else {
                    surface.setFrameRate(
                        0f,
                        Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                    )
                }
            } catch (_: Throwable) {
            }
        }
    }

    @TargetApi(Build.VERSION_CODES.S)
    private object AdpfHintHelper {
        fun createSession(activity: Activity, targetDurationNs: Long): Any? {
            val manager = try {
                activity.getSystemService(PerformanceHintManager::class.java)
            } catch (_: Throwable) {
                null
            } ?: return null

            val mainTid = Process.myTid()
            val tids = collectGameplayTids(mainTid)
            if (tids.size > 1) {
                try {
                    val session = manager.createHintSession(tids, targetDurationNs)
                    if (session != null) return session
                } catch (_: Throwable) {
                    // Retry with main UI thread tid alone if OEM rejects sibling thread tids.
                }
            }
            return try {
                manager.createHintSession(intArrayOf(mainTid), targetDurationNs)
            } catch (_: Throwable) {
                null
            }
        }

        fun closeSession(sessionObj: Any?) {
            val session = sessionObj as? PerformanceHintManager.Session ?: return
            try {
                session.close()
            } catch (_: Throwable) {
            }
        }

        private fun collectGameplayTids(mainTid: Int): IntArray {
            val tids = LinkedHashSet<Int>()
            tids.add(mainTid)
            try {
                val taskDir = File("/proc/self/task")
                val entries = taskDir.listFiles()
                if (entries != null) {
                    for (entry in entries) {
                        val tid = entry.name.toIntOrNull() ?: continue
                        val comm = try {
                            File(entry, "comm").readText().trim()
                        } catch (_: Throwable) {
                            continue
                        }
                        if (comm.endsWith(".ui") || comm.endsWith(".raster")) {
                            tids.add(tid)
                        }
                    }
                }
            } catch (_: Throwable) {
            }
            return tids.toIntArray()
        }
    }
}

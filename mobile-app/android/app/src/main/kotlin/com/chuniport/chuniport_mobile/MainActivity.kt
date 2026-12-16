package com.chuniport.chuniport_mobile

import android.content.pm.ActivityInfo
import android.os.Build
import android.os.Bundle
import android.view.Display
import android.view.InputDevice
import android.view.MotionEvent
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import kotlin.math.abs

class MainActivity : FlutterActivity() {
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

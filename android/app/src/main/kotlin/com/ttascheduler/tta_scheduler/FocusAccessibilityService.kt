package com.ttascheduler.tta_scheduler

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityWindowInfo
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast

class FocusAccessibilityService : AccessibilityService() {
    private val handler = Handler(Looper.getMainLooper())
    private val windowManager by lazy { getSystemService(WindowManager::class.java) }
    private var overlay: View? = null
    private data class Launch(val packageName: String, val windowId: Int, val elapsed: Long)
    private var recentLaunch: Launch? = null
    private var lastHomeAttempt = -1_000L
    private val watch = Runnable { updateFocus() }

    override fun onServiceConnected() {
        super.onServiceConnected()
        connected = true
        FocusCompletionSync.start(this)
        scheduleRefresh()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        if (event.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            val name = event.packageName?.toString()
            if (name != null && FocusRuntime.shouldWatch(this, name)) {
                recentLaunch = Launch(name, event.windowId, SystemClock.elapsedRealtime())
            }
        }
        scheduleRefresh()
    }

    private fun scheduleRefresh() {
        // A window-state event can arrive just before the new window has focus.
        handler.removeCallbacks(watch)
        handler.postDelayed(watch, 40L)
    }

    private fun updateFocus() {
        if (!FocusRuntime.hasSelectedApps(this) ||
            !getSystemService(PowerManager::class.java).isInteractive ||
            getSystemService(KeyguardManager::class.java).isKeyguardLocked) {
            hideOverlay()
            return
        }
        val now = SystemClock.elapsedRealtime()
        val hint = recentLaunch?.takeIf { now - it.elapsed < 1_000L }
        val foreground = foregroundPackage(hint)
        val selected = foreground != null && FocusRuntime.shouldWatch(this, foreground)
        if (foreground != null && FocusRuntime.mustBlock(this, foreground)) {
            showOverlay(now)
        } else {
            hideOverlay()
        }
        if (selected || hint != null) handler.postDelayed(watch, 400L)
    }

    @Suppress("DEPRECATION")
    private fun foregroundPackage(fallback: Launch?): String? {
        val interactive = windows
        try {
            val relevant = interactive.filter { it.type != AccessibilityWindowInfo.TYPE_ACCESSIBILITY_OVERLAY }
            val window = relevant.firstOrNull { it.isFocused }
                ?: relevant.firstOrNull { it.isActive }
                ?: return if (relevant.isEmpty()) fallback?.packageName else null
            if (window.type != AccessibilityWindowInfo.TYPE_APPLICATION) return null
            // Retrieve only package identity, without reading text or walking nodes.
            val root = if (Build.VERSION.SDK_INT >= 33) window.getRoot(0) else window.root
            try {
                return root?.packageName?.toString() ?: fallback?.takeIf { it.windowId == window.id }?.packageName
            } finally {
                if (Build.VERSION.SDK_INT < 33) root?.recycle()
            }
        } finally {
            if (Build.VERSION.SDK_INT < 33) interactive.forEach { it.recycle() }
        }
    }

    private fun showOverlay(now: Long) {
        if (overlay != null) return
        val view = createOverlay()
        try {
            windowManager.addView(view, WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
                PixelFormat.OPAQUE,
            ).apply { title = "Scheduler focus" })
            overlay = view
            FocusRuntime.notifyBlocked(this)
        } catch (error: RuntimeException) {
            if (error !is WindowManager.BadTokenException && error !is WindowManager.InvalidDisplayException) throw error
            // Keep retrying if the system missed the Home action during a window transition.
            if (now - lastHomeAttempt >= 800L) {
                lastHomeAttempt = now
                if (performGlobalAction(GLOBAL_ACTION_HOME)) FocusRuntime.notifyBlocked(this)
            }
        }
    }

    private fun createOverlay(): View = LinearLayout(this).apply {
        val inset = (24 * resources.displayMetrics.density).toInt()
        setPadding(inset, inset, inset, inset)
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
        setBackgroundColor(Color.rgb(237, 245, 255))
        isClickable = true
        addView(TextView(context).apply {
            setText(R.string.focus_block_title)
            setTextColor(Color.rgb(37, 53, 73))
            textSize = 22f
            gravity = Gravity.CENTER
        })
        addView(TextView(context).apply {
            setText(R.string.focus_block_message)
            setTextColor(Color.rgb(37, 53, 73))
            textSize = 16f
            gravity = Gravity.CENTER
            setPadding(0, inset / 2, 0, inset)
        })
        addView(Button(context).apply {
            setText(R.string.focus_block_center)
            setOnClickListener {
                try {
                    startActivity(FocusRuntime.centerActivity(context))
                } catch (_: SecurityException) {
                    FocusRuntime.notifyBlocked(context)
                    Toast.makeText(context, R.string.focus_block_center_hint, Toast.LENGTH_SHORT).show()
                }
            }
        })
        addView(Button(context).apply {
            setText(R.string.focus_block_home)
            setOnClickListener { performGlobalAction(GLOBAL_ACTION_HOME) }
        })
    }

    private fun hideOverlay() {
        val view = overlay ?: return
        overlay = null
        try {
            windowManager.removeViewImmediate(view)
        } catch (_: IllegalArgumentException) {
            // The system may already have removed the window after disconnecting the service.
        }
    }

    override fun onInterrupt() {
        recentLaunch = null
        handler.removeCallbacks(watch)
        hideOverlay()
    }

    override fun onUnbind(intent: Intent?): Boolean {
        connected = false
        onInterrupt()
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        connected = false
        onInterrupt()
        super.onDestroy()
    }

    companion object {
        @Volatile var connected = false
            private set
    }
}

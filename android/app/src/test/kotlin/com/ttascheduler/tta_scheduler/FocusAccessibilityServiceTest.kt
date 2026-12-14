package com.ttascheduler.tta_scheduler

import android.app.Application
import android.content.Context
import android.os.Looper
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Before
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadow.api.Shadow
import org.robolectric.shadows.ShadowWindowManagerImpl
import java.time.Duration
import java.time.LocalDateTime
import java.time.ZoneId

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28], application = Application::class)
@Suppress("DEPRECATION")
class FocusAccessibilityServiceTest {
    @Before fun disableNetwork() {
        FocusCompletionSync.allowNetwork = false
        FocusCompletionSync.clearForTests()
    }

    @After fun restoreClock() {
        ScheduleRuntime.clock = System::currentTimeMillis
        FocusCompletionSync.clearForTests()
        FocusCompletionSync.allowNetwork = true
    }

    @Test fun checksTheFocusedWindowAndRemovesTheBlockAfterCompletion() {
        val app = RuntimeEnvironment.getApplication()
        val selected = "com.example.video"
        val now = LocalDateTime.of(2026, 11, 29, 12, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        ScheduleRuntime.clock = { now }
        app.getSharedPreferences("tta_focus", Context.MODE_PRIVATE).edit().putStringSet("apps", setOf(selected)).commit()
        val past = JSONObject().put("id", 1).put("time", now - 60_000L)
            .put("title", "지금 할 계획").put("body", "지난 계획").put("checkAt", now)
        val later = JSONObject().put("id", 2).put("time", now + 60_000L)
            .put("title", "지금 할 계획").put("body", "다음 계획").put("checkAt", now + 120_000L)
        ScheduleRuntime.replace(app, JSONArray().put(past).put(later).toString(), 1)
        ScheduleRuntime.dismiss(app)

        val controller = Robolectric.buildService(FocusAccessibilityService::class.java).create()
        try {
            val service = controller.get()
            val accessibility = shadowOf(service)
            val manager = Shadow.extract<ShadowWindowManagerImpl>(service.getSystemService(WindowManager::class.java))
            val shade = window("com.android.systemui", AccessibilityWindowInfo.TYPE_SYSTEM, 2, true)
            fun video() = window(selected, AccessibilityWindowInfo.TYPE_APPLICATION, 1, true)
            fun refresh(vararg windows: AccessibilityWindowInfo) {
                accessibility.setWindows(windows.toList())
                service.onAccessibilityEvent(AccessibilityEvent.obtain(AccessibilityEvent.TYPE_WINDOWS_CHANGED).apply {
                    packageName = "com.android.systemui"
                })
                shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(60))
            }

            refresh(video())
            assertEquals(1, manager.views.size)
            refresh(shade, window(selected, AccessibilityWindowInfo.TYPE_APPLICATION, 1, false))
            assertEquals(0, manager.views.size)
            refresh(video())
            assertEquals(1, manager.views.size)

            val desktop = "a".repeat(32)
            FocusCompletionSync.applySnapshot(app, FocusCompletionSync.today(now), mapOf("p1_$desktop" to "$now:1"))
            accessibility.setWindows(listOf(video()))
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
            assertEquals(0, manager.views.size)
            FocusCompletionSync.applySnapshot(app, FocusCompletionSync.today(now), mapOf("p1_$desktop" to "${now + 1}:0"))
            refresh(video())
            assertEquals(1, manager.views.size)
        } finally {
            controller.destroy()
        }
    }

    private fun window(app: String, type: Int, id: Int, focused: Boolean): AccessibilityWindowInfo {
        val window = AccessibilityWindowInfo.obtain()
        shadowOf(window).apply {
            setType(type)
            setId(id)
            setFocused(focused)
            setRoot(AccessibilityNodeInfo.obtain().apply { packageName = app })
        }
        return window
    }
}

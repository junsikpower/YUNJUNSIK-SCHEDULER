package com.ttascheduler.tta_scheduler

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.os.Build
import android.provider.Settings
import org.json.JSONObject

class MainActivity : FlutterActivity() {
    private var bridge: MethodChannel? = null
    private val completionChanged = SharedPreferences.OnSharedPreferenceChangeListener { _, _ ->
        bridge?.invokeMethod("planCompletionChanged", null)
    }
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        bridge = MethodChannel(engine.dartExecutor.binaryMessenger, "tta/scheduler")
        FocusCompletionSync.prefs(this).registerOnSharedPreferenceChangeListener(completionChanged)
        bridge!!.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "replaceAlarms" -> result.success(ScheduleRuntime.replace(this,
                        call.argument<String>("events") ?: "[]", call.argument<Number>("revision")?.toLong() ?: 0,
                        call.argument<Number>("weeklyFallbackAt")?.toLong()))
                    "setEnabled" -> { ScheduleRuntime.setEnabled(this, call.argument<Number>("id")!!.toInt(), call.argument<Boolean>("enabled") == true); result.success(null) }
                    "status" -> result.success(ScheduleRuntime.status(this))
                    "setMonitorEnabled" -> { ScheduleRuntime.setMonitorEnabled(this, call.argument<Boolean>("enabled") == true); result.success(ScheduleRuntime.status(this)) }
                    "syncNow" -> ScheduleRuntime.sync(this) { result.success(ScheduleRuntime.status(this)) }
                    "authReady" -> {
                        FocusCompletionSync.start(this)
                        ScheduleRuntime.startMonitor(this)
                        ScheduleRuntime.sync(this) {}
                        result.success(null)
                    }
                    "requestBatteryPermission" -> { startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))); result.success(null) }
                    "openAppSettings" -> { startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))); result.success(null) }
                    "takeEditRequest" -> result.success(takeEdit())
                    "takeAlarmCenterRequest" -> result.success(takeAlarmCenter())
                    "planChecklist" -> result.success(FocusRuntime.checklist(this))
                    "focusSettings" -> result.success(FocusRuntime.settings(this))
                    "emergencyPause" -> result.success(FocusRuntime.emergencyPause(this))
                    "startEmergencyPause" -> { FocusRuntime.emergencyPause(this, start = true); result.success(null) }
                    "setBlockedApps" -> {
                        FocusRuntime.setApps(this, requireNotNull(call.arguments<List<String>>()))
                        result.success(null)
                    }
                    "openAccessibilitySettings" -> { startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)); result.success(null) }
                    "requestOverlayPermission" -> { startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))); result.success(null) }
                    "requestFullScreenPermission" -> { if (Build.VERSION.SDK_INT >= 34) startActivity(Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, Uri.parse("package:$packageName"))); result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) { result.error("scheduler", e.message, null) }
        }
        // Spark mode uses a direct change listener; no unused FCM token writes.
        ScheduleRuntime.ensureSyncJob(this)
    }
    private fun takeAlarmCenter(): Boolean {
        if (intent?.action != FocusRuntime.OPEN_CENTER) return false
        intent.action = null
        return true
    }
    private fun takeEdit(): Map<String, Any>? {
        val raw = intent?.getStringExtra("editEvent") ?: return null
        intent.removeExtra("editEvent")
        val event = JSONObject(raw)
        return mapOf("dateLabel" to event.optString("dateLabel"), "sourceText" to event.optString("sourceText"))
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        takeEdit()?.let { bridge?.invokeMethod("editPlan", it) }
        if (intent.action == FocusRuntime.OPEN_CENTER) bridge?.invokeMethod("openAlarmCenter", null, object : MethodChannel.Result {
            override fun success(result: Any?) { if (this@MainActivity.intent === intent) takeAlarmCenter() }
            override fun error(code: String, message: String?, details: Any?) {}
            override fun notImplemented() {}
        })
    }
    override fun onResume() {
        super.onResume()
        FocusCompletionSync.start(this)
        ScheduleRuntime.startMonitor(this)
        bridge?.invokeMethod("resumed", null)
    }
    override fun onDestroy() {
        FocusCompletionSync.prefs(this).unregisterOnSharedPreferenceChangeListener(completionChanged)
        bridge = null
        super.onDestroy()
    }
}

package com.ttascheduler.tta_scheduler

import android.accessibilityservice.AccessibilityService
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityManager
import android.widget.Toast
import java.time.Instant
import java.time.ZoneId

object FocusRuntime {
    const val OPEN_CENTER = "com.ttascheduler.tta_scheduler.OPEN_ALARM_CENTER"
    private const val CHANNEL = "tta_focus_block"
    private const val NOTICE = 21012

    private fun prefs(context: Context) = context.getSharedPreferences("tta_focus", Context.MODE_PRIVATE)
    private fun day(time: Long) = Instant.ofEpochMilli(time).atZone(ZoneId.systemDefault()).toLocalDate()
    private fun selected(context: Context) = prefs(context).getStringSet("apps", emptySet()).orEmpty()

    private data class Check(val id: Int, val time: Long, val label: String, val done: Boolean) {
        fun toMap() = mapOf("id" to id, "time" to time, "label" to label, "done" to done)
    }

    private fun checks(context: Context, before: Long? = null): List<Check> {
        val now = ScheduleRuntime.clock()
        val today = day(now)
        val store = prefs(context)
        val done = if (store.getString("day", null) == today.toString()) {
            store.getStringSet("completed", emptySet()).orEmpty()
        } else emptySet()
        return ScheduleRuntime.events(context).mapNotNull { event ->
            if (event.optString("title") != "지금 할 계획") return@mapNotNull null
            val time = event.getLong("time")
            if (time > now || day(time) != today || (before != null && time >= before) ||
                event.optLong("checkAt", time) > now) return@mapNotNull null
            val id = event.getInt("id")
            Check(id, time, event.optString("body"), id.toString() in done)
        }.sortedBy { it.time }
    }

    fun checklist(context: Context, before: Long? = null): List<Map<String, Any>> =
        checks(context, before).map { it.toMap() }

    @Synchronized fun setCompleted(context: Context, id: Int, done: Boolean) {
        if (checks(context).none { it.id == id }) return
        val today = day(ScheduleRuntime.clock()).toString()
        val store = prefs(context)
        val values = if (store.getString("day", null) == today) {
            store.getStringSet("completed", emptySet()).orEmpty().toMutableSet()
        } else mutableSetOf()
        if (done) values.add(id.toString()) else values.remove(id.toString())
        check(store.edit().putString("day", today).putStringSet("completed", values).commit())
        if (checks(context).all { it.done }) context.getSystemService(NotificationManager::class.java).cancel(NOTICE)
    }

    private fun apps(context: Context): Map<String, String> {
        val manager = context.packageManager
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        @Suppress("DEPRECATION")
        val homeApps = manager.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), 0)
            .map { it.activityInfo.packageName }.toSet()
        @Suppress("DEPRECATION")
        return manager.queryIntentActivities(launcher, 0)
            .filter { it.activityInfo.packageName != context.packageName && it.activityInfo.packageName !in homeApps }
            .associate { it.activityInfo.packageName to it.loadLabel(manager).toString() }
    }

    fun settings(context: Context): Map<String, Any> {
        val manager = context.getSystemService(AccessibilityManager::class.java)
        val component = ComponentName(context, FocusAccessibilityService::class.java)
        val enabled = manager.getEnabledAccessibilityServiceList(android.accessibilityservice.AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
            .any { ComponentName.unflattenFromString(it.id) == component }
        val selected = selected(context)
        val apps = apps(context).toMutableMap().apply { selected.forEach { putIfAbsent(it, it) } }
        return mapOf(
            "apps" to apps.entries.sortedWith(compareBy({ it.key !in selected }, { it.value.lowercase() }))
                .map { mapOf("id" to it.key, "label" to it.value) },
            "selected" to selected.toList(),
            "enabled" to enabled,
        )
    }

    fun setApps(context: Context, ids: List<String>) {
        val allowed = apps(context).keys + selected(context)
        check(prefs(context).edit().putStringSet("apps", ids.filter { it in allowed }.toSet()).commit())
        if (ids.isEmpty()) context.getSystemService(NotificationManager::class.java).cancel(NOTICE)
    }

    fun isSelected(context: Context, packageName: String) = packageName in selected(context)

    fun mustBlock(context: Context, packageName: String): Boolean =
        isSelected(context, packageName) && checks(context).any { !it.done }

    fun centerIntent(context: Context): PendingIntent = PendingIntent.getActivity(context, NOTICE,
        Intent(context, MainActivity::class.java).setAction(OPEN_CENTER)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    fun notifyBlocked(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "앱 차단 안내", NotificationManager.IMPORTANCE_LOW))
        val now = System.currentTimeMillis()
        val midnight = day(now).plusDays(1).atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
        manager.notify(NOTICE, Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_planner).setContentTitle("오늘의 지난 계획을 확인하세요")
            .setContentText("알림 센터에서 완료를 체크하면 앱을 열 수 있어요.")
            .setContentIntent(centerIntent(context)).setAutoCancel(true).setTimeoutAfter(midnight - now)
            .setVisibility(Notification.VISIBILITY_PRIVATE).build())
    }
}

class FocusAccessibilityService : AccessibilityService() {
    private val handler = Handler(Looper.getMainLooper())
    private var foreground = ""
    private val watch = object : Runnable {
        override fun run() {
            if (!FocusRuntime.isSelected(this@FocusAccessibilityService, foreground)) return
            if (FocusRuntime.mustBlock(this@FocusAccessibilityService, foreground) && performGlobalAction(GLOBAL_ACTION_HOME)) {
                foreground = ""
                Toast.makeText(this@FocusAccessibilityService,
                    "알림 센터에서 지난 계획을 완료하면 다시 열 수 있어요.", Toast.LENGTH_SHORT).show()
                FocusRuntime.notifyBlocked(this@FocusAccessibilityService)
            } else {
                handler.postDelayed(this, 1500L)
            }
        }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        foreground = event.packageName?.toString() ?: return
        handler.removeCallbacks(watch)
        handler.post(watch)
    }

    override fun onInterrupt() {
        foreground = ""
        handler.removeCallbacks(watch)
    }

    override fun onDestroy() {
        onInterrupt()
        super.onDestroy()
    }
}

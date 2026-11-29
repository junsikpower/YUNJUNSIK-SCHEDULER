package com.ttascheduler.tta_scheduler

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.accessibility.AccessibilityManager
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId

object FocusRuntime {
    const val OPEN_CENTER = "com.ttascheduler.tta_scheduler.OPEN_ALARM_CENTER"
    private const val CHANNEL = "tta_focus_block"
    private const val NOTICE = 21012

    private fun prefs(context: Context) = context.getSharedPreferences("tta_focus", Context.MODE_PRIVATE)
    private fun day(time: Long) = Instant.ofEpochMilli(time).atZone(ZoneId.systemDefault()).toLocalDate()
    private fun selected(context: Context) = prefs(context).getStringSet("apps", emptySet()).orEmpty()
    private const val PLAN_START = "지금 할 계획"

    private fun sectionDay(event: JSONObject) =
        event.optString("sectionDay").ifEmpty { day(event.getLong("time")).toString() }

    fun activeSection(context: Context, now: Long): String =
        activeSection(ScheduleRuntime.events(context), now)

    private fun activeSection(events: List<JSONObject>, now: Long): String {
        val today = FocusCompletionSync.today(now)
        return events.asSequence()
            .filter { it.optString("title") == PLAN_START && it.optLong("sectionUntil") > now }
            .map(::sectionDay).filter { it < today }.maxOrNull() ?: today
    }

    private data class Check(val id: Int, val time: Long, val label: String, val done: Boolean, val section: String) {
        fun toMap() = mapOf("id" to id, "time" to time, "label" to label, "done" to done)
    }

    private fun checks(context: Context, before: Long? = null): List<Check> {
        val now = ScheduleRuntime.clock()
        val events = ScheduleRuntime.events(context)
        val section = activeSection(events, now)
        val done = FocusCompletionSync.completed(context, section)
        return events.mapNotNull { event ->
            if (event.optString("title") != PLAN_START || sectionDay(event) != section) return@mapNotNull null
            val time = event.getLong("time")
            if (time > now || (before != null && time >= before) ||
                event.optLong("checkAt", time) > now) return@mapNotNull null
            val id = event.getInt("id")
            Check(id, time, event.optString("body"), id in done, section)
        }.sortedBy { it.time }
    }

    fun checklist(context: Context, before: Long? = null): List<Map<String, Any>> =
        checks(context, before).map { it.toMap() }

    fun checklistForAlarm(context: Context, event: JSONObject): List<Map<String, Any>> {
        val started = event.optLong("planStart", event.optLong("time"))
        val before = if (event.optString("title") == "계획 종료") event.getLong("time") + 1 else started
        return checklist(context, before)
    }

    @Synchronized fun setCompleted(context: Context, id: Int, done: Boolean) {
        val check = checks(context).firstOrNull { it.id == id } ?: return
        FocusCompletionSync.set(context, check.section, id, done)
        cancelBlockNoticeIfDone(context)
    }

    fun cancelBlockNoticeIfDone(context: Context) {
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
            "connected" to (enabled && FocusAccessibilityService.connected),
            "pendingChecks" to checks(context).count { !it.done },
        )
    }

    fun setApps(context: Context, ids: List<String>) {
        val allowed = apps(context).keys + selected(context)
        check(prefs(context).edit().putStringSet("apps", ids.filter { it in allowed }.toSet()).commit())
        if (ids.isEmpty()) context.getSystemService(NotificationManager::class.java).cancel(NOTICE)
    }

    fun hasSelectedApps(context: Context) = selected(context).isNotEmpty()

    fun isSelected(context: Context, packageName: String) = packageName in selected(context)

    fun mustBlock(context: Context, packageName: String): Boolean =
        isSelected(context, packageName) && checks(context).any { !it.done }

    fun centerActivity(context: Context): Intent =
        Intent(context, MainActivity::class.java).setAction(OPEN_CENTER)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)

    fun centerIntent(context: Context): PendingIntent = PendingIntent.getActivity(context, NOTICE,
        centerActivity(context),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    fun notifyBlocked(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "앱 차단 안내", NotificationManager.IMPORTANCE_LOW))
        val now = System.currentTimeMillis()
        val midnight = day(now).plusDays(1).atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
        manager.notify(NOTICE, Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_planner).setContentTitle("지난 계획을 확인하세요")
            .setContentText("알림 센터에서 완료를 체크하면 앱을 열 수 있어요.")
            .setContentIntent(centerIntent(context)).setAutoCancel(true).setTimeoutAfter(midnight - now)
            .setVisibility(Notification.VISIBILITY_PRIVATE).build())
    }
}

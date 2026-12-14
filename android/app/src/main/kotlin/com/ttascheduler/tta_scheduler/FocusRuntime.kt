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
    private const val LOCK = "lockedSection"
    private const val FROZEN = "appsBeforeNextPlan"
    private const val EDITED_AT = "appsEditedAt"
    private const val HALF_HOUR = 30 * 60 * 1000L

    private fun isEssential(context: Context, id: String) =
        id == context.packageName || id == "com.android.settings" || id == "com.android.systemui"

    private data class Gate(val overnight: Boolean, val released: Boolean)

    // Same boundaries as Dart focusGate. The last lock survives a reboot, a
    // missing schedule and the earlier one-hour checklist handoff.
    @Synchronized private fun gate(context: Context, events: List<JSONObject>, now: Long): Gate {
        val store = prefs(context)
        val old = store.getString(LOCK, null)
        var locked = old
        val starts = events.filter { it.optString("title") == PLAN_START }
        val latest = starts.asSequence().filter { it.getLong("time") <= now }
            .map(::sectionDay).maxOrNull()
        if (latest != null && (old == null || latest > old)) {
            val end = starts.asSequence().filter { sectionDay(it) == latest }
                .maxOf { it.optLong("sectionEnd", it.optLong("checkAt", it.getLong("time"))) }
            locked = if (end <= now) latest else null
        }
        val section = locked
        val released = section != null && starts.any {
            sectionDay(it) > section && it.getLong("time") <= now + HALF_HOUR
        }
        // A removed/postponed plan during the briefing window restores the
        // gate. Only an actual later start retires the saved anchor.
        if (locked != old) store.edit().putString(LOCK, locked).commit()
        return Gate(locked != null && !released, released)
    }

    private fun held(context: Context) = prefs(context).getStringSet(FROZEN, null)

    @Synchronized private fun effective(
        context: Context, events: List<JSONObject>, now: Long,
    ): Set<String> {
        val frozen = held(context) ?: return selected(context)
        val edited = prefs(context).getLong(EDITED_AT, now)
        if (events.none { it.optString("title") == PLAN_START &&
                it.getLong("time") > edited && it.getLong("time") <= now }) return frozen
        prefs(context).edit().remove(FROZEN).remove(EDITED_AT).commit()
        return selected(context)
    }

    fun observeSchedule(context: Context, events: List<JSONObject>) {
        val now = ScheduleRuntime.clock()
        gate(context, events, now)
        effective(context, events, now)
    }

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

    private fun checks(
        context: Context, before: Long? = null, now: Long = ScheduleRuntime.clock(),
        events: List<JSONObject> = ScheduleRuntime.events(context),
    ): List<Check> {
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
        val at = event.optLong("time", -1)
        if (event.optBoolean("isDigest") || at < 0 || at > ScheduleRuntime.clock()) return emptyList()
        val events = ScheduleRuntime.events(context)
        // If a start consumes a simultaneous end alarm, attach the finished
        // plan's review to the same card. An unrelated start is read-only.
        val boundary = event.optString("title") == "계획 종료" || events.any {
            it.optString("title") == PLAN_START && it.optLong("checkAt", it.getLong("time")) == at &&
                (it.getLong("time") < at || it.getInt("id") == event.optInt("id", -1))
        }
        return if (!boundary) emptyList() else checks(context, at + 1, at, events).map { it.toMap() }
    }

    fun setCompleted(context: Context, id: Int, done: Boolean, alarm: JSONObject) {
        check(checklistForAlarm(context, alarm).any { it["id"] == id })
        val check = checks(context).firstOrNull { it.id == id } ?: error("Review expired")
        FocusCompletionSync.set(context, check.section, id, done)
        cancelBlockNoticeIfDone(context)
    }

    fun cancelBlockNoticeIfDone(context: Context) {
        if (!gate(context, ScheduleRuntime.events(context), ScheduleRuntime.clock()).overnight &&
            checks(context).all { it.done }) context.getSystemService(NotificationManager::class.java).cancel(NOTICE)
    }

    private fun apps(context: Context): Map<String, String> {
        val manager = context.packageManager
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        @Suppress("DEPRECATION")
        val homeApps = manager.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), 0)
            .map { it.activityInfo.packageName }.toSet()
        @Suppress("DEPRECATION")
        return manager.queryIntentActivities(launcher, 0)
            .filter { !isEssential(context, it.activityInfo.packageName) && it.activityInfo.packageName !in homeApps }
            .associate { it.activityInfo.packageName to it.loadLabel(manager).toString() }
    }

    fun settings(context: Context): Map<String, Any> {
        val manager = context.getSystemService(AccessibilityManager::class.java)
        val component = ComponentName(context, FocusAccessibilityService::class.java)
        val enabled = manager.getEnabledAccessibilityServiceList(android.accessibilityservice.AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
            .any { ComponentName.unflattenFromString(it.id) == component }
        val now = ScheduleRuntime.clock()
        val events = ScheduleRuntime.events(context)
        val selected = selected(context).filterNot { isEssential(context, it) }.toSet()
        val apps = apps(context).toMutableMap().apply { selected.forEach { putIfAbsent(it, it) } }
        return mapOf(
            "apps" to apps.entries.sortedWith(compareBy({ it.key !in selected }, { it.value.lowercase() }))
                .map { mapOf("id" to it.key, "label" to it.value) },
            "selected" to selected.toList(),
            "overnight" to gate(context, events, now).overnight,
            "activeSelection" to effective(context, events, now).any { !isEssential(context, it) },
            "enabled" to enabled,
            "connected" to (enabled && FocusAccessibilityService.connected),
            "pendingChecks" to checks(context).count { !it.done },
        )
    }

    @Synchronized fun setApps(context: Context, ids: List<String>) {
        val allowed = apps(context).keys + selected(context)
        val now = ScheduleRuntime.clock()
        val frozen = effective(context, ScheduleRuntime.events(context), now).toSet()
        val next = ids.filter { it in allowed && !isEssential(context, it) }.toSet()
        check(prefs(context).edit().putStringSet(FROZEN, frozen)
            .putLong(EDITED_AT, now).putStringSet("apps", next).commit())
        if (frozen.isEmpty()) context.getSystemService(NotificationManager::class.java).cancel(NOTICE)
    }

    // Watch both choices so a pending app already in the foreground is
    // rechecked at the next start. Only effective() may actually block it.
    fun hasSelectedApps(context: Context) =
        selected(context).isNotEmpty() || !held(context).isNullOrEmpty()

    fun shouldWatch(context: Context, packageName: String) =
        !isEssential(context, packageName) &&
            (packageName in selected(context) || packageName in held(context).orEmpty())

    private const val PAUSE_MILLIS = 20 * 60 * 1000L
    private data class Pause(val remaining: Int, val until: Long, val hasSession: Boolean)

    @Synchronized private fun pause(
        context: Context, events: List<JSONObject>, now: Long, start: Boolean = false,
    ): Pause {
        val store = prefs(context)
        val previous = store.getString("pauseSession", "").orEmpty()
        val latest = events.asSequence()
            .filter { it.optString("title") == PLAN_START && it.getLong("time") <= now }
            .map(::sectionDay).maxOrNull().orEmpty()
        val session = maxOf(previous, latest)
        val oldUsed = store.getInt("pauseUsed", 0)
        val oldEnd = store.getLong("pauseEnd", 0)
        var used = if (session > previous) 0 else oldUsed
        var end = if (oldEnd > now && oldEnd <= now + PAUSE_MILLIS) oldEnd else 0L
        if (start) {
            check(session.isNotEmpty() && used < 2 && end == 0L)
            used++
            end = now + PAUSE_MILLIS
        }
        if (session.isNotEmpty() && (session != previous || used != oldUsed || end != oldEnd)) {
            check(store.edit().putString("pauseSession", session).putInt("pauseUsed", used)
                .putLong("pauseEnd", end).commit())
        }
        return Pause(2 - used, end, session.isNotEmpty())
    }

    @Synchronized fun emergencyPause(context: Context, start: Boolean = false): Map<String, Any> {
        val now = ScheduleRuntime.clock()
        val events = ScheduleRuntime.events(context)
        val blocked = effective(context, events, now).isNotEmpty() &&
            blockRequired(context, events, now)
        if (start) check(blocked)
        val state = pause(context, events, now, start)
        if (start) context.getSystemService(NotificationManager::class.java).cancel(NOTICE)
        return mapOf("remaining" to state.remaining, "until" to state.until,
            "available" to (state.hasSession && blocked))
    }

    private fun blockRequired(context: Context, events: List<JSONObject>, now: Long): Boolean {
        val gate = gate(context, events, now)
        return gate.overnight || (!gate.released && checks(context, now = now, events = events).any { !it.done })
    }

    fun mustBlock(context: Context, packageName: String): Boolean {
        if (!shouldWatch(context, packageName)) return false
        val now = ScheduleRuntime.clock()
        val events = ScheduleRuntime.events(context)
        if (packageName !in effective(context, events, now)) return false
        return pause(context, events, now).until == 0L && blockRequired(context, events, now)
    }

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
        manager.notify(NOTICE, Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_planner).setContentTitle("선택한 앱 차단 중")
            .setContentText("완료 현황과 다음 계획을 알림 센터에서 확인하세요.")
            .setContentIntent(centerIntent(context)).setAutoCancel(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE).build())
    }
}

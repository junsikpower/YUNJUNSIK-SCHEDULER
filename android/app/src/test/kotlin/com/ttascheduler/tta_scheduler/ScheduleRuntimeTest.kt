package com.ttascheduler.tta_scheduler

import android.app.AlarmManager
import android.app.Application
import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Before
import org.junit.After
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.LocalDateTime
import java.time.ZoneId

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28, 36], application = Application::class)
class ScheduleRuntimeTest {
    private lateinit var app: Application
    private var now = 1_800_000_000_000L
    private fun events(count: Int, base: Long) = JSONArray().apply {
        for (i in 1..count) put(JSONObject().put("id", i).put("time", base + i * 60_000L)
            .put("title", "지금 할 계획").put("body", "계획 $i").put("isDigest", false))
    }.toString()

    @Before fun setup() {
        FocusCompletionSync.allowNetwork = false
        FocusCompletionSync.clearForTests()
        app = RuntimeEnvironment.getApplication()
        app.getSharedPreferences("tta_native_v2", Context.MODE_PRIVATE).edit().clear().commit()
        ScheduleRuntime.monitorRunning = false
        ScheduleRuntime.monitorConnected = false
        ScheduleRuntime.clock = { now }
    }

    @After fun cleanup() {
        ScheduleRuntime.clock = System::currentTimeMillis
        FocusCompletionSync.clearForTests()
        FocusCompletionSync.allowNetwork = true
    }

    @Test fun olderAsyncResponsePreservesNewerReservationsAndRevision() {
        ScheduleRuntime.replace(app, events(3, now), 12)
        val result = ScheduleRuntime.replace(app, "[]", 11)
        assertEquals(true, result["ignored"])
        assertEquals(3, shadowOf(app.getSystemService(AlarmManager::class.java)).scheduledAlarms.size)
        assertEquals(12, (ScheduleRuntime.status(app)["appliedRevision"] as Long).toInt())
    }

    @Test fun deliveringAlarmRefillsThe400ReservationWindow() {
        ScheduleRuntime.replace(app, events(401, now), 1)
        val alarmManager = shadowOf(app.getSystemService(AlarmManager::class.java))
        assertEquals(400, alarmManager.scheduledAlarms.size)
        now += 61_000L
        ScheduleRuntime.fire(app, 1)
        assertEquals(400, alarmManager.scheduledAlarms.size)
        val prefs = app.getSharedPreferences("tta_native_v2", Context.MODE_PRIVATE)
        assertEquals(1, prefs.getInt("shownGeneralId", -1))
        assertTrue(prefs.getLong("deliveredGeneral", 0) > 0)
    }

    @Test fun monitorOptOutKeepsStoredAlarmsAndDoesNotRestart() {
        ScheduleRuntime.replace(app, events(2, now), 4)
        ScheduleRuntime.setMonitorEnabled(app, true)
        assertTrue(ScheduleRuntime.monitorEnabled(app))
        assertEquals(ScheduleMonitorService::class.java.name, shadowOf(app).nextStartedService.component!!.className)
        ScheduleRuntime.setMonitorEnabled(app, false)
        ScheduleRuntime.startMonitor(app)
        assertFalse(ScheduleRuntime.monitorEnabled(app))
        assertNull(shadowOf(app).nextStartedService)
        assertEquals(2, shadowOf(app.getSystemService(AlarmManager::class.java)).scheduledAlarms.size)
    }

    @Test fun wakeRecoveryKeepsLatestOrdinaryAlarmAndSeparateDigest() {
        val raw = JSONArray()
        fun add(id: Int, ago: Long, digest: Boolean) {
            raw.put(JSONObject().put("id", id).put("time", now - ago)
                .put("title", if (digest) "하루 브리핑" else "지금 할 계획")
                .put("body", "계획 $id").put("isDigest", digest))
        }
        add(1, 180_000, false); add(2, 60_000, false); add(3, 120_000, true)
        ScheduleRuntime.replace(app, raw.toString(), 5)
        ScheduleRuntime.recoverDue(app, now - 300_000)
        val prefs = app.getSharedPreferences("tta_native_v2", Context.MODE_PRIVATE)
        assertEquals(2, prefs.getInt("shownGeneralId", -1))
        assertEquals(now - 60_000, prefs.getLong("deliveredGeneral", 0))
        assertEquals(now - 120_000, prefs.getLong("deliveredDigest", 0))
        // Repeating an older pending broadcast cannot replace the latest card.
        ScheduleRuntime.fire(app, 1)
        assertEquals(2, prefs.getInt("shownGeneralId", -1))
    }

    @Test fun previousPlanControlsOnlySelectedAppsAndResetsOnTheNextDay() {
        now = LocalDateTime.of(2026, 11, 29, 12, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        val selected = "com.example.selected"
        app.getSharedPreferences("tta_focus", Context.MODE_PRIVATE).edit().putStringSet("apps", setOf(selected)).commit()
        val raw = JSONArray().put(JSONObject().put("id", 1).put("time", now - 120_000L)
            .put("title", "지금 할 계획").put("body", "지난 계획").put("checkAt", now))
            .put(JSONObject().put("id", 2).put("time", now)
                .put("title", "지금 할 계획").put("body", "현재 계획").put("checkAt", now + 60_000L))
        ScheduleRuntime.replace(app, raw.toString(), 1)
        assertEquals(listOf(1), FocusRuntime.checklist(app, now).map { it["id"] })
        assertTrue(FocusRuntime.mustBlock(app, selected))
        assertFalse(FocusRuntime.mustBlock(app, "com.example.allowed"))
        FocusRuntime.setCompleted(app, 1, true)
        assertFalse(FocusRuntime.mustBlock(app, selected))
        now += 60_000L
        assertTrue(FocusRuntime.mustBlock(app, selected))
        FocusRuntime.setCompleted(app, 2, true)
        assertFalse(FocusRuntime.mustBlock(app, selected))
        now += 24 * 60 * 60 * 1000L
        assertTrue(FocusRuntime.checklist(app).isEmpty())
        assertFalse(FocusRuntime.mustBlock(app, selected))
    }

    @Test fun fallbackReservationIsRemovedWhenTheNextPlanIsSaved() {
        val alarms = shadowOf(app.getSystemService(AlarmManager::class.java))
        val deadline = System.currentTimeMillis() + 60_000L
        ScheduleRuntime.replace(app, "[]", 1, deadline)
        assertEquals(1, alarms.scheduledAlarms.size)
        ScheduleRuntime.replace(app, "[]", 2, 0)
        assertTrue(alarms.scheduledAlarms.isEmpty())
        ScheduleRuntime.replace(app, "[]", 1, deadline)
        assertTrue(alarms.scheduledAlarms.isEmpty())
    }

    @Test fun overnightChecklistKeepsItsSectionAndSyncKeyAcrossMidnight() {
        fun time(day: Int, hour: Int, minute: Int = 0) =
            LocalDateTime.of(2026, 11, day, hour, minute)
                .atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        now = time(29, 23, 59)
        val handoff = time(30, 8)
        fun event(id: Int, start: Long, due: Long, date: String, until: Long = 0) =
            JSONObject().put("id", id).put("title", "지금 할 계획").put("time", start)
                .put("checkAt", due).put("sectionDay", date).put("sectionUntil", until)
        val raw = JSONArray()
            .put(event(1, time(29, 22), time(29, 23), "2026-11-29", handoff))
            .put(event(2, time(29, 23), time(30, 1), "2026-11-29", handoff))
            .put(event(3, time(30, 9), time(30, 10), "2026-11-30"))
        ScheduleRuntime.replace(app, raw.toString(), 1)
        FocusRuntime.setCompleted(app, 1, true)
        now = time(30, 0, 30)
        assertEquals(listOf(true), FocusRuntime.checklist(app).map { it["done"] })
        now = time(30, 1)
        assertEquals(listOf(true, false), FocusRuntime.checklist(app).map { it["done"] })
        FocusRuntime.setCompleted(app, 2, true)
        assertEquals(setOf(1, 2), FocusCompletionSync.completed(app, "2026-11-29"))
        now = handoff
        assertTrue(FocusRuntime.checklist(app).isEmpty())
        now = time(30, 10)
        assertEquals(listOf(3), FocusRuntime.checklist(app).map { it["id"] })
    }

    @Test fun endAlarmIncludesThePlanThatJustBecameCheckable() {
        now = LocalDateTime.of(2026, 11, 29, 12, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        val start = now - 60_000L
        val plan = JSONObject().put("id", 1).put("time", start)
            .put("title", "지금 할 계획").put("body", "한 가지 계획").put("checkAt", now)
        ScheduleRuntime.replace(app, JSONArray().put(plan).toString(), 1)
        val startAlarm = JSONObject().put("time", start).put("planStart", start).put("title", "지금 할 계획")
        val endAlarm = JSONObject().put("time", now).put("planStart", start).put("title", "계획 종료")
        assertTrue(FocusRuntime.checklistForAlarm(app, startAlarm).isEmpty())
        assertEquals(listOf(1), FocusRuntime.checklistForAlarm(app, endAlarm).map { it["id"] })
    }
}

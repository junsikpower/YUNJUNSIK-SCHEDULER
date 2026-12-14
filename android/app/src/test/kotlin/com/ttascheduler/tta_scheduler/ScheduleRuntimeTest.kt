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
        app.getSharedPreferences("tta_focus", Context.MODE_PRIVATE).edit().clear().commit()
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

    @Test fun pauseSurvivesMidnightAndRestoresBlockingBeforeNextSession() {
        val zone = ZoneId.systemDefault()
        fun at(day: Int, hour: Int, minute: Int) =
            LocalDateTime.of(2027, 1, day, hour, minute).atZone(zone).toInstant().toEpochMilli()
        val client = "test.example.distraction"
        app.getSharedPreferences("tta_focus", Context.MODE_PRIVATE).edit()
            .putStringSet("apps", setOf(client)).commit()
        now = at(1, 23, 55)
        fun row(id: Int, day: Int, hour: Int) = JSONObject()
            .put("id", id).put("time", at(day, hour, 0))
            .put("title", "지금 할 계획").put("body", "테스트 계획")
            .put("sectionDay", "2027-01-0" + day)
            .put("checkAt", at(day, hour, 1)).put("sectionEnd", at(day, hour, 1))
        ScheduleRuntime.replace(app, JSONArray().put(row(1, 1, 22))
            .put(row(2, 2, 9)).toString(), 1)
        assertTrue(FocusRuntime.mustBlock(app, client))
        assertEquals(1, FocusRuntime.emergencyPause(app, start = true)["remaining"])
        now = at(2, 0, 5)
        assertFalse(FocusRuntime.mustBlock(app, client))
        assertEquals(1, FocusRuntime.emergencyPause(app)["remaining"])
        now = at(2, 0, 15)
        assertTrue(FocusRuntime.mustBlock(app, client))
        assertEquals(0, FocusRuntime.emergencyPause(app, start = true)["remaining"])
        now = at(2, 0, 35)
        assertTrue(FocusRuntime.mustBlock(app, client))
        assertEquals(0, FocusRuntime.emergencyPause(app)["remaining"])
        now = at(2, 9, 0)
        assertEquals(2, FocusRuntime.emergencyPause(app)["remaining"])
    }

    @Test fun rapidSavedEditsReplaceOldReservationsOnlyOnce() {
        val original = now + 90 * 60_000
        val first = now + 30 * 60_000
        val latest = now + 45 * 60_000
        val tomorrow = original + 24 * 60 * 60_000
        fun plan(id: Int, time: Long) = JSONArray().put(JSONObject()
            .put("id", id).put("time", time).put("title", "지금 할 계획"))
            .put(JSONObject().put("id", 90).put("time", tomorrow).put("title", "지금 할 계획"))
            .toString()
        ScheduleRuntime.replace(app, plan(1, original), 1)
        ScheduleRuntime.replace(app, plan(2, first), 2)
        ScheduleRuntime.replace(app, plan(3, latest), 3)
        assertEquals(true, ScheduleRuntime.replace(app, plan(2, first), 2)["ignored"])
        val alarms = shadowOf(app.getSystemService(AlarmManager::class.java)).scheduledAlarms
        assertEquals(listOf(latest, tomorrow), alarms.map { it.triggerAtTime }.sorted())
        assertEquals(listOf(3, 90), ScheduleRuntime.events(app).map { it.getInt("id") })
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

    @Test fun ordinaryReviewUnlocksButLastReviewAndMidnightKeepSelectedAppsBlocked() {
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
        FocusRuntime.setCompleted(app, 1, true, raw.getJSONObject(1))
        assertFalse(FocusRuntime.mustBlock(app, selected))
        now += 60_000L
        assertTrue(FocusRuntime.mustBlock(app, selected))
        FocusRuntime.setCompleted(app, 2, true, JSONObject().put("time", now).put("title", "계획 종료"))
        assertTrue(FocusRuntime.checklist(app).all { it["done"] == true })
        assertTrue(FocusRuntime.mustBlock(app, selected))
        now += 24 * 60 * 60 * 1000L
        assertTrue(FocusRuntime.checklist(app).isEmpty())
        assertTrue(FocusRuntime.mustBlock(app, selected))
    }

    @Test fun editsWaitForAnActualStartAndTheNightSurvivesEmptySyncedDays() {
        now = LocalDateTime.of(2026, 11, 25, 12, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        val a = "com.example.video"
        val b = "com.example.game"
        val prefs = app.getSharedPreferences("tta_focus", Context.MODE_PRIVATE)
        prefs.edit().putStringSet("apps", setOf(a, b, app.packageName, "com.android.settings", "com.android.systemui")).commit()
        fun start(id: Int, at: Long, end: Long) = JSONObject().put("id", id).put("time", at)
            .put("title", "지금 할 계획").put("checkAt", end)
        val raw = JSONArray().put(start(1, now - 120000L, now - 60000L))
            .put(start(2, now - 60000L, now + 60000L)).put(start(3, now + 60000L, now + 120000L))
        ScheduleRuntime.replace(app, raw.toString(), 1)
        FocusRuntime.setApps(app, listOf(b))
        assertEquals(setOf(b), prefs.getStringSet("apps", emptySet()))
        assertTrue(FocusRuntime.mustBlock(app, a))
        assertTrue(FocusRuntime.mustBlock(app, b))
        assertFalse(FocusRuntime.mustBlock(app, app.packageName))
        assertFalse(FocusRuntime.mustBlock(app, "com.android.settings"))
        assertFalse(FocusRuntime.mustBlock(app, "com.android.systemui"))
        raw.getJSONObject(1).put("body", "편집한 계획").put("id", 99)
        ScheduleRuntime.replace(app, raw.toString(), 2)
        assertTrue(FocusRuntime.mustBlock(app, a))
        now += 60000L
        assertFalse(FocusRuntime.mustBlock(app, a))
        assertTrue(FocusRuntime.mustBlock(app, b))
        now += 60000L
        // Replacement may be the first callback after wake: latch BEFORE clearing.
        ScheduleRuntime.replace(app, "[]", 3)
        FocusRuntime.setApps(app, emptyList())
        now += 3 * 24 * 60 * 60 * 1000L
        assertTrue(FocusRuntime.mustBlock(app, b))
        assertFalse(FocusRuntime.mustBlock(app, a))
        val next = now + 30 * 60 * 1000L + 1
        val copy = JSONArray().put(start(4, next, next + 3600000L))
        ScheduleRuntime.replace(app, copy.toString(), 4)
        assertTrue(FocusRuntime.mustBlock(app, b))
        now++
        assertFalse(FocusRuntime.mustBlock(app, b))
        assertTrue(prefs.contains("appsBeforeNextPlan"))
        ScheduleRuntime.replace(app, "[]", 5)
        assertTrue(FocusRuntime.mustBlock(app, b))
        ScheduleRuntime.replace(app, copy.toString(), 6)
        assertFalse(FocusRuntime.mustBlock(app, b))
        now = next
        FocusRuntime.observeSchedule(app, ScheduleRuntime.events(app))
        assertFalse(prefs.contains("appsBeforeNextPlan"))
        now += 3600000L
        assertFalse(FocusRuntime.mustBlock(app, b))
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
        FocusRuntime.setCompleted(app, 1, true, raw.getJSONObject(1))
        now = time(30, 0, 30)
        assertEquals(listOf(true), FocusRuntime.checklist(app).map { it["done"] })
        now = time(30, 1)
        assertEquals(listOf(true, false), FocusRuntime.checklist(app).map { it["done"] })
        FocusRuntime.setCompleted(app, 2, true, JSONObject().put("time", now).put("title", "계획 종료"))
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
        assertTrue(runCatching { FocusRuntime.setCompleted(app, 1, true, startAlarm) }.isFailure)
        assertFalse(FocusRuntime.checklist(app).single()["done"] as Boolean)
        assertEquals(listOf(1), FocusRuntime.checklistForAlarm(app, endAlarm).map { it["id"] })
    }
}

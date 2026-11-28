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
        app = RuntimeEnvironment.getApplication()
        app.getSharedPreferences("tta_native_v2", Context.MODE_PRIVATE).edit().clear().commit()
        ScheduleRuntime.monitorRunning = false
        ScheduleRuntime.monitorConnected = false
        ScheduleRuntime.clock = { now }
    }

    @After fun cleanup() { ScheduleRuntime.clock = System::currentTimeMillis }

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
}

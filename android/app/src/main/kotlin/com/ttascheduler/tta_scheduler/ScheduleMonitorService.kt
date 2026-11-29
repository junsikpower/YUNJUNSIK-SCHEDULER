package com.ttascheduler.tta_scheduler

import android.app.*
import android.content.Intent
import android.os.Handler
import android.os.Looper
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.MetadataChanges

/** User-enabled personal alarm watch. No polling server, wake lock, or server key.
 * Owns a visible stop control, local missed-alarm recovery and a change stream.
 * This is a declared special-use alarm monitor, not a dataSync timeout restart.
 */
class ScheduleMonitorService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var subscription: ListenerRegistration? = null
    private var retryDelay = 60_000L
    private var checkpoint = System.currentTimeMillis()
    private val retry = Runnable { listen() }
    private val tick = object : Runnable {
        override fun run() {
            if (!ScheduleRuntime.monitorEnabled(this@ScheduleMonitorService)) { stopSelf(); return }
            ScheduleRuntime.recoverDue(this@ScheduleMonitorService, checkpoint)
            checkpoint = System.currentTimeMillis()
            updateNotice()
            handler.postDelayed(this, 60_000L)
        }
    }

    override fun onBind(intent: Intent?) = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            ScheduleRuntime.setMonitorEnabled(this, false)
            stopSelf()
            return START_NOT_STICKY
        }
        if (!ScheduleRuntime.monitorEnabled(this)) { stopSelf(); return START_NOT_STICKY }
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "상시 일정 지킴이", NotificationManager.IMPORTANCE_LOW).apply {
            description = "앱 화면을 닫아도 일정 변경을 받고 예약 알람을 지켜요"; setShowBadge(false)
        })
        try {
            startForeground(NOTICE, notification())
        } catch (e: Exception) {
            ScheduleRuntime.recordSyncError(this, "지킴이 실행: ${e.javaClass.simpleName}")
            stopSelf(); return START_NOT_STICKY
        }
        if (!ScheduleRuntime.monitorRunning) {
            ScheduleRuntime.monitorRunning = true
            FocusCompletionSync.start(this)
            checkpoint = System.currentTimeMillis()
            listen()
            handler.post(tick)
        }
        return START_STICKY
    }

    private fun listen() {
        if (!ScheduleRuntime.monitorRunning || !ScheduleRuntime.monitorEnabled(this)) return
        subscription?.remove()
        handler.removeCallbacks(retry)
        subscription = ScheduleRuntime.latestEntryQuery().addSnapshotListener(ScheduleRuntime.cloudExecutor, MetadataChanges.INCLUDE) { snapshot, error ->
            if (!ScheduleRuntime.monitorRunning) return@addSnapshotListener
            if (error != null) {
                ScheduleRuntime.monitorConnected = false
                ScheduleRuntime.recordSyncError(this, "변경 연결: ${error.code}")
                updateNotice()
                // Firestore reconnects transient network failures itself. Terminal
                // errors are retried with bounded backoff, never in a tight loop.
                val delay = if (error.code.name == "RESOURCE_EXHAUSTED") 3_600_000L else retryDelay
                handler.postDelayed(retry, delay)
                retryDelay = (retryDelay * 2).coerceAtMost(900_000L)
                return@addSnapshotListener
            }
            if (snapshot == null) return@addSnapshotListener
            if (snapshot.metadata.isFromCache || snapshot.metadata.hasPendingWrites()) {
                ScheduleRuntime.monitorConnected = false
                updateNotice()
                return@addSnapshotListener
            }
            ScheduleRuntime.monitorConnected = true
            retryDelay = 60_000L
            ScheduleRuntime.applyCloudDocument(this, snapshot.documents.firstOrNull()) { updateNotice() }
        }
    }

    private fun notification(): Notification {
        val open = PendingIntent.getActivity(this, 21009, Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val stop = PendingIntent.getService(this, 21010, Intent(this, ScheduleMonitorService::class.java).setAction(STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val state = if (ScheduleRuntime.monitorConnected) "변경 수신 중" else "연결 확인 중 · 저장된 알람 유지"
        return Notification.Builder(this, CHANNEL).setSmallIcon(R.drawable.ic_stat_planner)
            .setContentTitle("일정 지킴이 · $state").setContentText(ScheduleRuntime.nextAlarmSummary(this))
            .setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE).setVisibility(Notification.VISIBILITY_PRIVATE)
            .addAction(Notification.Action.Builder(null, "지킴이 끄기", stop).build()).build()
    }
    private fun updateNotice() {
        if (ScheduleRuntime.monitorRunning) getSystemService(NotificationManager::class.java).notify(NOTICE, notification())
    }
    override fun onDestroy() {
        ScheduleRuntime.monitorRunning = false
        ScheduleRuntime.monitorConnected = false
        subscription?.remove(); subscription = null
        handler.removeCallbacksAndMessages(null)
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
    companion object {
        private const val NOTICE = 21008
        private const val CHANNEL = "tta_schedule_monitor"
        private const val STOP = "STOP_MONITOR"
    }
}

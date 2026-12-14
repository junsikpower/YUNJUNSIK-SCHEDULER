package com.ttascheduler.tta_scheduler

import android.app.*
import android.app.job.*
import android.content.*
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.*
import android.provider.Settings
import android.view.*
import android.widget.*
import com.google.firebase.Timestamp
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.Query
import com.google.firebase.firestore.Source
import com.google.firebase.firestore.DocumentSnapshot
import org.json.JSONArray
import org.json.JSONObject

object ScheduleRuntime {
    internal var clock: () -> Long = System::currentTimeMillis
    val cloudExecutor = java.util.concurrent.Executors.newSingleThreadExecutor()
    @Volatile var monitorRunning = false
    @Volatile var monitorConnected = false
    private const val CHANNEL = "tta_schedule_v2"
    private const val GENERAL = 21001
    private const val DIGEST = 21002
    private const val SERVICE = 21003
    private fun prefs(c: Context) = c.getSharedPreferences("tta_native_v2", Context.MODE_PRIVATE)
    private fun alarms(c: Context) = c.getSystemService(AlarmManager::class.java)
    private fun notices(c: Context) = c.getSystemService(NotificationManager::class.java)
    internal fun events(c: Context): List<JSONObject> {
        val array = JSONArray(prefs(c).getString("events", "[]"))
        return (0 until array.length()).map { array.getJSONObject(it) }
    }
    private fun disabled(c: Context) = prefs(c).getStringSet("disabled", emptySet()) ?: emptySet()
    private fun pending(c: Context, id: Int) = PendingIntent.getBroadcast(c, id,
        Intent(c, ScheduleAlarmReceiver::class.java).putExtra("eventId", id), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    @Synchronized fun replace(c: Context, raw: String, revision: Long = 0, weeklyFallbackAt: Long? = null): Map<String, Any> {
        if (revision > 0 && revision < prefs(c).getLong("appliedRevision", 0)) return mapOf("scheduled" to 0, "ignored" to true)
        val next = JSONArray(raw)
        // Validate before canceling any existing reservation.
        for (i in 0 until next.length()) { next.getJSONObject(i).getInt("id"); next.getJSONObject(i).getLong("time") }
        val shown = prefs(c).getInt("shownGeneralId", -1)
        if (shown >= 0 && (0 until next.length()).none { next.getJSONObject(it).getInt("id") == shown }) dismiss(c)
        val oldEvents = events(c)
        FocusRuntime.observeSchedule(c, oldEvents)
        for (e in oldEvents) alarms(c).cancel(pending(c, e.getInt("id")))
        prefs(c).edit().putString("events", raw).apply { if (revision > 0) putLong("appliedRevision", revision) }.commit()
        FocusRuntime.observeSchedule(c, (0 until next.length()).map { next.getJSONObject(it) })
        if (weeklyFallbackAt != null) WeeklyFallbackRuntime.observe(c, weeklyFallbackAt, revision)
        var count = 0
        val now = clock()
        for (i in 0 until next.length()) {
            val e = next.getJSONObject(i)
            if (e.getLong("time") <= now || disabled(c).contains(e.getInt("id").toString())) continue
            val pi = pending(c, e.getInt("id"))
            if (Build.VERSION.SDK_INT < 31 || alarms(c).canScheduleExactAlarms()) {
                alarms(c).setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, e.getLong("time"), pi)
            } else {
                alarms(c).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, e.getLong("time"), pi)
            }
            count++
            if (count >= 400) break
        }
        return mapOf("scheduled" to count)
    }
    @Synchronized fun setEnabled(c: Context, id: Int, enabled: Boolean) {
        val ids = disabled(c).toMutableSet()
        if (enabled) ids.remove(id.toString()) else ids.add(id.toString())
        prefs(c).edit().putStringSet("disabled", ids).commit()
        replace(c, prefs(c).getString("events", "[]")!!)
    }
    fun status(c: Context): Map<String, Any> = mapOf(
        "notifications" to notices(c).areNotificationsEnabled(),
        "exact" to (Build.VERSION.SDK_INT < 31 || alarms(c).canScheduleExactAlarms()),
        "overlay" to Settings.canDrawOverlays(c),
        "fullScreen" to (Build.VERSION.SDK_INT < 34 || notices(c).canUseFullScreenIntent()),
        "monitorEnabled" to monitorEnabled(c),
        "monitorRunning" to monitorRunning,
        "monitorConnected" to monitorConnected,
        "batteryUnrestricted" to c.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(c.packageName),
        "appliedRevision" to prefs(c).getLong("appliedRevision", 0),
        "lastCheckedAt" to prefs(c).getLong("lastCheckedAt", 0),
        "lastSync" to prefs(c).getLong("cloudVersion", 0),
        "syncError" to (prefs(c).getString("syncError", "") ?: ""))

    fun monitorEnabled(c: Context) = prefs(c).getBoolean("monitorEnabled", false)
    fun recordSyncError(c: Context, message: String) { prefs(c).edit().putString("syncError", message).apply() }
    fun setMonitorEnabled(c: Context, enabled: Boolean) {
        // A user-visible toggle owns this preference; system restarts only resume it.
        prefs(c).edit().putBoolean("monitorEnabled", enabled).commit()
        if (enabled) startMonitor(c) else c.stopService(Intent(c, ScheduleMonitorService::class.java))
    }
    fun startMonitor(c: Context) {
        if (!monitorEnabled(c) || monitorRunning) return
        try { c.startForegroundService(Intent(c, ScheduleMonitorService::class.java)) }
        catch (e: Exception) { recordSyncError(c, "지킴이 시작 대기: ${e.javaClass.simpleName}") }
    }
    fun latestEntryQuery() = FirebaseFirestore.getInstance().collection("schedules").document("user_default")
        .collection("entries").orderBy("updatedAt", Query.Direction.DESCENDING).limit(1)

    fun nextAlarmSummary(c: Context): String {
        val now = clock()
        val next = events(c).filter { it.getLong("time") > now && !disabled(c).contains(it.getInt("id").toString()) }
            .minByOrNull { it.getLong("time") } ?: return "다음 계획을 기다리고 있어요"
        val time = java.text.SimpleDateFormat("M/d HH:mm", java.util.Locale.KOREA).format(java.util.Date(next.getLong("time")))
        return "$time · ${next.optString("body").lineSequence().firstOrNull() ?: "계획"}"
    }
    fun recoverDue(c: Context, after: Long) {
        val now = clock()
        events(c).filter { it.getLong("time") in (after + 1)..now && !disabled(c).contains(it.getInt("id").toString()) }
            .groupBy { it.optBoolean("isDigest") }.values.forEach { group ->
                group.maxWithOrNull(compareBy<JSONObject> { it.getLong("time") }
                    .thenBy { if (it.optString("title") == "지금 할 계획") 1 else 0 }.thenBy { it.getInt("id") })
                    ?.let { fire(c, it.getInt("id")) }
            }
    }

    fun sync(c: Context, finished: () -> Unit = {}) {
        latestEntryQuery().get(Source.SERVER)
            .addOnSuccessListener(cloudExecutor) { applyCloudDocument(c, it.documents.firstOrNull(), finished) }
            .addOnFailureListener { recordSyncError(c, it.javaClass.simpleName); finished() }
    }
    fun applyCloudDocument(c: Context, doc: DocumentSnapshot?, finished: () -> Unit = {}) {
        try {
            if (doc == null) { finished(); return }
            require(doc.getLong("alarmSchema") == 2L) { "새 앱에서 한 번 저장해 주세요" }
            val version = (doc.get("updatedAt") as? Timestamp)?.toDate()?.time ?: 0L
            val revision = doc.getLong("revision") ?: 0L
            synchronized(this) {
                if (revision < prefs(c).getLong("appliedRevision", 0) || version < prefs(c).getLong("cloudVersion", 0)) {
                    finished(); return
                }
                // Server metadata confirmation of an already applied revision needs
                // no chunk download and no cancellation/rearming of exact alarms.
                if (revision > 0 && (revision == prefs(c).getLong("cloudRevision", 0) ||
                    (doc.getLong("weeklyFallbackAt") == null && revision == prefs(c).getLong("appliedRevision", 0)))) {
                    prefs(c).edit().putLong("lastCheckedAt", System.currentTimeMillis()).putString("syncError", "").apply()
                    finished(); return
                }
            }
            fun applyEvents(raw: String) {
                synchronized(this) {
                    val previous = prefs(c).getLong("appliedRevision", 0)
                    // The same revision from an older writer can omit overnight checklist rows.
                    val keepLocalSections = revision == previous &&
                        !raw.contains("\"sectionDay\":") && events(c).any { it.has("sectionDay") }
                    val result = if (keepLocalSections) emptyMap()
                        else replace(c, raw, revision, doc.getLong("weeklyFallbackAt"))
                    if (result["ignored"] != true) {
                        prefs(c).edit().putLong("cloudVersion", version).putLong("cloudRevision", revision)
                            .putLong("lastCheckedAt", System.currentTimeMillis()).putString("syncError", "").apply()
                    }
                }
            }
            if (doc.getString("storageFormat") == "chunks-v1") {
                val hash = requireNotNull(doc.getString("payloadHash"))
                doc.reference.collection("payloadChunks").whereEqualTo("hash", hash).get(Source.SERVER)
                    .addOnSuccessListener(cloudExecutor) { parts ->
                        try {
                            val ordered = parts.documents.sortedBy { it.getLong("index") }
                            require(ordered.size.toLong() == doc.getLong("chunkCount"))
                            ordered.forEachIndexed { index, part -> require(part.getLong("index") == index.toLong()) }
                            val payload = ordered.joinToString("") { it.getString("content") ?: "" }
                            val actual = java.security.MessageDigest.getInstance("SHA-256").digest(payload.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
                            require(actual == hash)
                            applyEvents(JSONObject(payload).getJSONArray("alarmEvents").toString())
                        } catch (e: Exception) { recordSyncError(c, "Chunks: ${e.javaClass.simpleName}") }
                        finished()
                    }.addOnFailureListener { recordSyncError(c, "Chunks unavailable: ${it.javaClass.simpleName}"); finished() }
            } else {
                val list = doc.get("alarmEvents") as? List<*> ?: emptyList<Any>()
                applyEvents(JSONArray(list).toString())
                finished()
            }
        } catch (e: Exception) { recordSyncError(c, e.message ?: e.javaClass.simpleName); finished() }
    }
    fun ensureSyncJob(c: Context) {
        val job = JobInfo.Builder(21004, ComponentName(c, ScheduleSyncJob::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPersisted(true).setPeriodic(15 * 60 * 1000L).build()
        c.getSystemService(JobScheduler::class.java).schedule(job)
    }

    fun editIntent(c: Context, e: JSONObject): PendingIntent = PendingIntent.getActivity(c, e.getInt("id"),
        Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra("editEvent", e.toString()), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    fun dismissIntent(c: Context, e: JSONObject): PendingIntent = PendingIntent.getBroadcast(c, if (e.optBoolean("isDigest")) 21007 else 21005,
        Intent(c, ScheduleAlarmReceiver::class.java).setAction("DISMISS").putExtra("isDigest", e.optBoolean("isDigest")), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    fun notification(c: Context, e: JSONObject): Notification {
        notices(c).createNotificationChannel(NotificationChannel(CHANNEL, "계획 알람", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "지금 할 계획과 하루 브리핑"; enableVibration(true)
        })
        val builder = Notification.Builder(c, CHANNEL).setSmallIcon(R.drawable.ic_stat_planner)
            .setContentTitle(e.optString("title")).setContentText(e.optString("body"))
            .setStyle(Notification.BigTextStyle().bigText(e.optString("body")))
            .setContentIntent(editIntent(c, e)).setAutoCancel(true).setCategory(Notification.CATEGORY_ALARM)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .addAction(Notification.Action.Builder(null, "계획 수정", editIntent(c, e)).build())
            .addAction(Notification.Action.Builder(null, "닫기", dismissIntent(c, e)).build())
        if (!e.optBoolean("isDigest")) {
            val full = PendingIntent.getActivity(c, 21006, Intent(c, ScheduleAlarmActivity::class.java)
                .putExtra("event", e.toString()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            if (FocusRuntime.checklistForAlarm(c, e).isNotEmpty()) {
                builder.addAction(Notification.Action.Builder(null, "완료 체크", full).build())
            }
            if (Build.VERSION.SDK_INT < 34 || notices(c).canUseFullScreenIntent()) {
                builder.setFullScreenIntent(full, true)
            }
        }
        return builder.build()
    }
    fun dismiss(c: Context, digest: Boolean = false) {
        if (digest) { notices(c).cancel(DIGEST); return }
        c.stopService(Intent(c, ScheduleOverlayService::class.java))
        notices(c).cancel(GENERAL)
        c.sendBroadcast(Intent("${c.packageName}.DISMISS").setPackage(c.packageName))
    }
    @Synchronized fun fire(c: Context, id: Int) {
        val now = clock()
        val eligible = events(c).filter { it.getLong("time") <= now && !disabled(c).contains(it.getInt("id").toString()) }
        val event = eligible.find { it.getInt("id") == id } ?: return
        val digest = event.optBoolean("isDigest")
        val latest = eligible.filter { it.optBoolean("isDigest") == digest }.maxWithOrNull(compareBy<JSONObject> { it.getLong("time") }.thenBy { if (it.optString("title") == "지금 할 계획") 1 else 0 }.thenBy { it.getInt("id") }) ?: return
        if (latest.getInt("id") != id) return
        val key = if (digest) "deliveredDigest" else "deliveredGeneral"
        val time = event.getLong("time")
        if (prefs(c).getLong(key, 0) >= time) return
        prefs(c).edit().putLong(key, time).commit()
        if (!digest) prefs(c).edit().putInt("shownGeneralId", id).apply()
        // Refill the rolling 400-reservation window after each delivered event.
        replace(c, prefs(c).getString("events", "[]")!!)
        if (!notices(c).areNotificationsEnabled()) return
        notices(c).notify(if (digest) DIGEST else GENERAL, notification(c, event))
        if (!digest && Settings.canDrawOverlays(c) && !c.getSystemService(KeyguardManager::class.java).isKeyguardLocked) {
            try { c.startForegroundService(Intent(c, ScheduleOverlayService::class.java).putExtra("event", event.toString())) }
            catch (e: Exception) { prefs(c).edit().putString("syncError", "Overlay: ${e.javaClass.simpleName}").apply() }
        }
    }
    fun restore(c: Context) {
        replace(c, prefs(c).getString("events", "[]")!!)
        WeeklyFallbackRuntime.arm(c)
        ensureSyncJob(c)
        sync(c)
    }
    fun serviceNotificationId() = SERVICE
}

class ScheduleAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent) {
        if (intent.action == "DISMISS") { ScheduleRuntime.dismiss(c, intent.getBooleanExtra("isDigest", false)); return }
        if (intent.action == WeeklyFallbackRuntime.ACTION) { WeeklyFallbackRuntime.enqueue(c); return }
        if (intent.action != null) {
            ScheduleRuntime.restore(c)
            // Only system boot/update actions restart an explicitly enabled monitor.
            // An exact-alarm delivery never silently enables a stopped monitor.
            if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) ScheduleRuntime.startMonitor(c)
            return
        }
        ScheduleRuntime.fire(c, intent.getIntExtra("eventId", -1))
    }
}
class ScheduleSyncJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean { ScheduleRuntime.sync(this) { jobFinished(params, false) }; return true }
    override fun onStopJob(params: JobParameters) = true
}

private fun card(c: Context, event: JSONObject, close: () -> Unit, edit: () -> Unit): LinearLayout {
    fun dp(v: Int) = (v * c.resources.displayMetrics.density).toInt()
    return LinearLayout(c).apply {
        orientation = LinearLayout.VERTICAL; setPadding(dp(24), dp(22), dp(24), dp(18))
        background = GradientDrawable().apply { setColor(Color.rgb(255, 255, 255)); cornerRadius = dp(28).toFloat(); setStroke(dp(1), Color.rgb(207, 222, 237)) }
        elevation = dp(14).toFloat()
        addView(TextView(c).apply { text = event.optString("dateLabel"); setTextColor(Color.rgb(45, 105, 178)); textSize = 13f })
        addView(TextView(c).apply { text = event.optString("title"); textSize = 22f; setTextColor(Color.rgb(37, 53, 73)); setPadding(0, dp(10), 0, dp(10)) })
        addView(TextView(c).apply { text = event.optString("body"); textSize = 17f; maxLines = 8; setTextColor(Color.rgb(37, 53, 73)) })
        val previous = FocusRuntime.checklistForAlarm(c, event)
        if (previous.isNotEmpty()) {
            val boxes = mutableMapOf<Int, CheckBox>()
            val completionPrefs = FocusCompletionSync.prefs(c)
            val updateChecks = SharedPreferences.OnSharedPreferenceChangeListener { _, _ ->
                for (item in FocusRuntime.checklistForAlarm(c, event)) {
                    boxes[item.getValue("id") as Int]?.isChecked = item.getValue("done") as Boolean
                }
            }
            addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
                override fun onViewAttachedToWindow(view: View) {
                    completionPrefs.registerOnSharedPreferenceChangeListener(updateChecks)
                    updateChecks.onSharedPreferenceChanged(completionPrefs, null)
                }
                override fun onViewDetachedFromWindow(view: View) {
                    completionPrefs.unregisterOnSharedPreferenceChangeListener(updateChecks)
                }
            })
            addView(TextView(c).apply {
                text = "계획 종료 · 완료 체크"; textSize = 14f
                setTextColor(Color.rgb(45, 105, 178)); setPadding(0, dp(12), 0, 0)
            })
            val height = minOf(dp(200), c.resources.displayMetrics.heightPixels / 3)
            addView(ScrollView(c).apply {
                layoutParams = LinearLayout.LayoutParams(-1, minOf(height, dp(48) * previous.size))
                addView(LinearLayout(c).apply {
                    orientation = LinearLayout.VERTICAL
                    previous.forEach { item ->
                        val id = item.getValue("id") as Int
                        addView(CheckBox(c).apply {
                            boxes[id] = this
                            text = item.getValue("label") as String
                            isChecked = item.getValue("done") as Boolean
                            minHeight = dp(48)
                            setTextColor(Color.rgb(37, 53, 73))
                            setOnClickListener {
                                try { FocusRuntime.setCompleted(c, id, isChecked, event) }
                                catch (_: IllegalStateException) {
                                    isChecked = !isChecked
                                    Toast.makeText(c, "완료 기록을 저장할 수 없어요.", Toast.LENGTH_SHORT).show()
                                }
                            }
                        })
                    }
                })
            })
        }
        addView(LinearLayout(c).apply {
            gravity = Gravity.END; setPadding(0, dp(16), 0, 0)
            addView(Button(c).apply { text = "× 닫기"; setOnClickListener { close() } })
            addView(Button(c).apply { text = "계획 수정"; setOnClickListener { edit() } })
        })
    }
}
class ScheduleOverlayService : Service() {
    private var view: View? = null
    private lateinit var wm: WindowManager
    override fun onBind(intent: Intent?) = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val raw = intent?.getStringExtra("event") ?: run { stopSelf(); return START_NOT_STICKY }
        val event = JSONObject(raw)
        // The foreground-service indicator is separate from the replaceable alarm.
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel("tta_overlay_service", "일정 카드 표시", NotificationManager.IMPORTANCE_LOW))
        startForeground(ScheduleRuntime.serviceNotificationId(), Notification.Builder(this, "tta_overlay_service")
            .setSmallIcon(R.drawable.ic_stat_planner).setContentTitle("일정 카드를 표시하고 있어요")
            .setContentIntent(ScheduleRuntime.editIntent(this, event)).setOngoing(true).build())
        wm = getSystemService(WindowManager::class.java)
        view?.let { wm.removeView(it) }
        view = card(this, event, { ScheduleRuntime.dismiss(this) }, {
            ScheduleRuntime.editIntent(this, event).send(); ScheduleRuntime.dismiss(this)
        })
        try {
            val width = (resources.displayMetrics.widthPixels - 32 * resources.displayMetrics.density).toInt()
            wm.addView(view, WindowManager.LayoutParams(width, WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY, WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
                PixelFormat.TRANSLUCENT).apply { gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL; y = (70 * resources.displayMetrics.density).toInt() })
        } catch (_: Exception) { stopSelf() }
        return START_NOT_STICKY
    }
    override fun onDestroy() { view?.let { try { wm.removeView(it) } catch (_: Exception) {} }; view = null; super.onDestroy() }
}
class ScheduleAlarmActivity : Activity() {
    private val dismissReceiver = object : BroadcastReceiver() { override fun onReceive(c: Context, i: Intent) { finish() } }
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setShowWhenLocked(true); setTurnScreenOn(true)
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(dismissReceiver, IntentFilter("$packageName.DISMISS"), RECEIVER_NOT_EXPORTED)
        else @Suppress("DEPRECATION") registerReceiver(dismissReceiver, IntentFilter("$packageName.DISMISS"))
        render()
    }
    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); setIntent(intent); render() }
    private fun render() {
        val e = JSONObject(intent.getStringExtra("event") ?: "{}")
        setContentView(LinearLayout(this).apply {
            gravity = Gravity.CENTER; setPadding(24, 24, 24, 24); setBackgroundColor(Color.rgb(237, 245, 255))
            addView(card(this@ScheduleAlarmActivity, e, { ScheduleRuntime.dismiss(this@ScheduleAlarmActivity); finish() }, {
                val launch = { ScheduleRuntime.editIntent(this@ScheduleAlarmActivity, e).send(); ScheduleRuntime.dismiss(this@ScheduleAlarmActivity); finish() }
                if (getSystemService(KeyguardManager::class.java).isKeyguardLocked) {
                    getSystemService(KeyguardManager::class.java).requestDismissKeyguard(this@ScheduleAlarmActivity, object : KeyguardManager.KeyguardDismissCallback() { override fun onDismissSucceeded() { launch() } })
                } else launch()
            }))
        })
    }
    override fun onDestroy() { unregisterReceiver(dismissReceiver); super.onDestroy() }
}

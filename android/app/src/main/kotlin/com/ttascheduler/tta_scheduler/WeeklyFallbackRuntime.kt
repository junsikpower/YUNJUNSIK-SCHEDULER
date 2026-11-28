package com.ttascheduler.tta_scheduler

import android.app.AlarmManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

object WeeklyFallbackRuntime {
    const val ACTION = "com.ttascheduler.tta_scheduler.WEEKLY_FALLBACK"
    private const val ID = 21011
    private const val DEADLINE = "deadline"
    private const val REVISION = "revision"

    private fun prefs(context: Context) = context.getSharedPreferences("tta_weekly_fallback", Context.MODE_PRIVATE)
    private fun pending(context: Context) = PendingIntent.getBroadcast(context, ID,
        Intent(context, ScheduleAlarmReceiver::class.java).setAction(ACTION),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    @Synchronized fun observe(context: Context, deadline: Long, revision: Long) {
        val storage = prefs(context)
        if (deadline == storage.getLong(DEADLINE, 0) && revision == storage.getLong(REVISION, 0)) return
        if (!storage.edit().putLong(DEADLINE, deadline).putLong(REVISION, revision).commit()) return
        arm(context)
    }

    @Synchronized fun arm(context: Context, retryDelay: Long = 1000L) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        val intent = pending(context)
        alarms.cancel(intent)
        val at = prefs(context).getLong(DEADLINE, 0)
        if (at <= 0 || alreadyChecked(context, at)) return
        val time = maxOf(at, System.currentTimeMillis() + retryDelay)
        if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) {
            try {
                alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, intent)
                return
            } catch (_: SecurityException) { /* Permission can change after the check. */ }
        }
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, intent)
    }

    @Synchronized fun enqueue(context: Context) {
        val storage = prefs(context)
        val at = storage.getLong(DEADLINE, 0)
        if (at <= 0 || at > System.currentTimeMillis() || alreadyChecked(context, at)) return
        val revision = storage.getLong(REVISION, 0)
        val jobs = context.getSystemService(JobScheduler::class.java)
        if (jobs.getPendingJob(ID)?.extras?.let { matches(context, it) } == true) return
        val job = JobInfo.Builder(ID, ComponentName(context, WeeklyFallbackJob::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setBackoffCriteria(60_000L, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
            .setPersisted(true)
            .setExtras(PersistableBundle().apply { putLong(DEADLINE, at); putLong(REVISION, revision) })
            .build()
        if (jobs.schedule(job) != JobScheduler.RESULT_SUCCESS) arm(context, 60_000L)
    }

    @Synchronized fun matches(context: Context, job: PersistableBundle): Boolean {
        val storage = prefs(context)
        return job.getLong(DEADLINE) > 0 && job.getLong(DEADLINE) == storage.getLong(DEADLINE, 0) &&
            job.getLong(REVISION) == storage.getLong(REVISION, 0)
    }

    @Synchronized fun finish(context: Context, job: PersistableBundle) {
        if (!matches(context, job)) return
        val storage = prefs(context)
        storage.edit().putLong("checkedDeadline", job.getLong(DEADLINE))
            .putLong("checkedRevision", job.getLong(REVISION)).commit()
        context.getSystemService(AlarmManager::class.java).cancel(pending(context))
    }

    private fun alreadyChecked(context: Context, deadline: Long): Boolean {
        val storage = prefs(context)
        return deadline == storage.getLong("checkedDeadline", 0) &&
            storage.getLong(REVISION, 0) == storage.getLong("checkedRevision", 0)
    }
}

class WeeklyFallbackJob : JobService() {
    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var active: JobParameters? = null

    override fun onStartJob(params: JobParameters): Boolean {
        if (!WeeklyFallbackRuntime.matches(this, params.extras)) return false
        active = params
        try {
            val flutter = FlutterEngine(applicationContext)
            engine = flutter
            MethodChannel(flutter.dartExecutor.binaryMessenger, "tta/weekly_fallback").setMethodCallHandler { call, result ->
                if (call.method == "finished") {
                    val success = call.arguments == true
                    result.success(null)
                    main.post { complete(params, success) }
                } else result.notImplemented()
            }
            val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
            flutter.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(bundle, "runWeeklyFallback"))
            main.postDelayed({ complete(params, false) }, 60_000L)
        } catch (_: Exception) {
            main.post { complete(params, false) }
        }
        return true
    }

    private fun complete(params: JobParameters, success: Boolean) {
        if (active !== params) return
        if (success) {
            WeeklyFallbackRuntime.finish(this, params.extras)
            ScheduleRuntime.sync(applicationContext)
        }
        release()
        jobFinished(params, !success && WeeklyFallbackRuntime.matches(this, params.extras))
    }

    private fun release() {
        active = null
        main.removeCallbacksAndMessages(null)
        engine?.destroy()
        engine = null
    }

    override fun onStopJob(params: JobParameters): Boolean {
        if (active === params) release()
        return WeeklyFallbackRuntime.matches(this, params.extras)
    }

    override fun onDestroy() {
        release()
        super.onDestroy()
    }
}

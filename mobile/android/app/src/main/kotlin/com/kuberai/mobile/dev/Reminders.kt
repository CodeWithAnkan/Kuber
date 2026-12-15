package com.kuberai.mobile.dev

import android.Manifest
import android.app.*
import android.app.job.*
import android.content.*
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

// All entry points run on the main looper. One replaceable alarm covers every
// bill, including simultaneous due dates, without consuming per-app alarm slots.
object Reminders {
    private const val CHANNEL = "bill_due"
    private const val ID = 7201
    private const val FLAGS = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    var generation = 0L
        private set

    private fun prefs(c: Context) = c.getSharedPreferences(CHANNEL, Context.MODE_PRIVATE)
    fun enabled(c: Context) = prefs(c).getBoolean("enabled", false)

    fun reset(c: Context) {
        sync(c, emptyMap<String, Any>())
    }

    private fun allowed(c: Context): Boolean {
        val manager = c.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 24 && !manager.areNotificationsEnabled()) return false
        return Build.VERSION.SDK_INT < 26 ||
            manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    fun configure(activity: Activity, action: String): String {
        val stored = prefs(activity)
        when (action) {
            "enable" -> {
                stored.edit().putBoolean("enabled", true).apply()
                if (Build.VERSION.SDK_INT >= 33 && !allowed(activity)) {
                    activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), ID)
                }
            }
            "disable" -> {
                stored.edit().putBoolean("enabled", false).apply()
                sync(activity, emptyMap<String, Any>())
            }
            "settings" -> activity.startActivity(Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + activity.packageName)
            ))
        }
        return when {
            !enabled(activity) -> "off"
            !allowed(activity) -> "blocked"
            else -> "on"
        }
    }

    fun sync(c: Context, plan: Map<*, *>) {
        generation++
        val stored = prefs(c)
        val previous = stored.getStringSet("posted", emptySet()).orEmpty()
        val active = enabled(c)
        val next = (plan["next"] as? Number)?.toLong()
        val alarms = c.getSystemService(AlarmManager::class.java)
        val wake = PendingIntent.getBroadcast(c, ID, Intent(c, ReminderReceiver::class.java), FLAGS)
        if (active && next != null) {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, wake)
        } else {
            alarms.cancel(wake)
        }
        val manager = c.getSystemService(NotificationManager::class.java)
        val alerts = plan["alerts"] as? Map<*, *>
        val posted = mutableSetOf<String>()
        if (active && allowed(c) && !alerts.isNullOrEmpty()) {
            if (Build.VERSION.SDK_INT >= 26) {
                manager.createNotificationChannel(NotificationChannel(
                    CHANNEL, "Bill reminders", NotificationManager.IMPORTANCE_DEFAULT
                ))
            }
            val open = PendingIntent.getActivity(c, ID, Intent(c, MainActivity::class.java), FLAGS)
            for ((key, message) in alerts) {
                if (key !is String || message !is String) continue
                if (key !in previous) {
                    val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(c, CHANNEL)
                        else @Suppress("DEPRECATION") Notification.Builder(c)
                    manager.notify(key, ID, builder.setSmallIcon(R.drawable.ic_reminder)
                        .setContentTitle("Kuber · Bill reminder").setContentText(message)
                        .setVisibility(Notification.VISIBILITY_PRIVATE)
                        .setContentIntent(open).setAutoCancel(true).setOnlyAlertOnce(true).build())
                }
                posted.add(key)
            }
        }
        for (key in previous - posted) manager.cancel(key, ID)
        if (posted != previous) stored.edit().putStringSet("posted", posted).apply()
    }
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!Reminders.enabled(context)) return
        val job = JobInfo.Builder(7201, ComponentName(context, ReminderJob::class.java))
            .setOverrideDeadline(0).build()
        context.getSystemService(JobScheduler::class.java).schedule(job)
    }
}

// Use the same Dart planner on boot and alarm delivery. Never post from a
// stored copy of a bill that might have been paid, edited or removed.
class ReminderJob : JobService() {
    private var engine: FlutterEngine? = null

    override fun onStartJob(params: JobParameters): Boolean {
        if (!Reminders.enabled(this)) return false
        val version = Reminders.generation
        try {
            val worker = FlutterEngine(this)
            engine = worker
            MethodChannel(worker.dartExecutor.binaryMessenger, "kuberai/reminderJob")
                .setMethodCallHandler { call, result ->
                    if (worker !== engine) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    val retry = try {
                        if (call.method == "apply" && version == Reminders.generation) {
                            Reminders.sync(this, call.arguments as Map<*, *>)
                        }
                        call.method != "apply"
                    } catch (_: Exception) { true }
                    result.success(null)
                    finish(params, retry)
                }
            val path = FlutterInjector.instance().flutterLoader().findAppBundlePath()
            worker.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(path, "reminderJob"))
        } catch (_: Exception) {
            finish(params, true)
        }
        return true
    }

    private fun finish(params: JobParameters, retry: Boolean) {
        val worker = engine
        engine = null
        android.os.Handler(mainLooper).post {
            worker?.destroy()
            jobFinished(params, retry)
        }
    }

    override fun onStopJob(params: JobParameters): Boolean {
        engine?.destroy()
        engine = null
        return Reminders.enabled(this)
    }
}

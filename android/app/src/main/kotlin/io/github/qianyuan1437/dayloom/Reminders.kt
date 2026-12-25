package io.github.qianyuan1437.dayloom

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.os.Build
import android.provider.Settings
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.concurrent.Executors

private const val WAKE = "io.github.qianyuan1437.dayloom.WAKE"
private const val STOP = "io.github.qianyuan1437.dayloom.STOP"
private const val ALERT_ID = 1439
private const val ALERT_SPEC = "dayloom.alert"
private const val RING = "dayloom_alarms"
private const val NOTICE = "dayloom_reminders"

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        Reminders.worker.execute {
            try {
                if (intent.action == STOP) {
                    val id = intent.getStringExtra("entry") ?: return@execute
                    context.getSystemService(NotificationManager::class.java)?.cancel(id, ALERT_ID)
                } else {
                    // Alarm, reboot, upgrade, clock change or restored exact access.
                    // No Flutter engine or network access needed.
                    Reminders.reconcile(context)
                }
            } finally {
                pending.finish()
            }
        }
    }
}

private data class Reminder(
    val id: String,
    val at: String,
    val title: String,
    val body: String,
    val ring: Boolean,
) {
    fun json() = JSONObject().put("id", id).put("at", at)
        .put("title", title).put("body", body).put("ring", ring)
}

internal object Reminders {
    const val OPEN = "io.github.qianyuan1437.dayloom.OPEN"
    val worker = Executors.newSingleThreadExecutor()
    private const val FLAGS = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    private const val MINUTE = 60_000L

    private fun exact(alarms: AlarmManager) =
        Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()

    fun status(app: Context): Map<String, Boolean> = mapOf(
        "notifications" to app.getSystemService(NotificationManager::class.java)!!.areNotificationsEnabled(),
        "exact" to exact(app.getSystemService(AlarmManager::class.java)!!),
    )

    // One queue, not one alarm per event. Store local clock strings and reparse
    // in the current time zone on every pass. Records are private to this app.
    fun reconcile(app: Context, replacement: List<*>? = null) {
        val storage = app.getSharedPreferences("dayloom_alarms", Context.MODE_PRIVATE)
        val saved = storage.getString("queue", "[]")!!
        val array = JSONArray(saved)
        val previous = (0 until array.length()).associate { index ->
            val row = array.getJSONObject(index)
            val item = Reminder(row.getString("id"), row.getString("at"), row.getString("title"),
                row.getString("body"), row.getBoolean("ring"))
            item.id to item
        }
        val items = replacement?.map { raw ->
            val row = raw as Map<*, *>
            Reminder(row["id"] as String, row["at"] as String, row["title"] as String,
                row["body"] as String, row["ring"] as Boolean)
        } ?: previous.values

        val notifications = app.getSystemService(NotificationManager::class.java)!!
        // System broadcasts see pending events only. Only a complete snapshot
        // from Flutter can tell us which previously posted alerts are stale.
        val active = mutableMapOf<String, Notification>()
        if (replacement != null) {
            for (post in notifications.activeNotifications) {
                if (post.id == ALERT_ID && post.tag != null) active[post.tag] = post.notification
            }
        }
        val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS", Locale.US)
        val now = System.currentTimeMillis()
        val pending = JSONArray()
        val due = mutableListOf<Pair<Reminder, Long>>()
        var wakeAt = Long.MAX_VALUE
        var ring = false
        for (item in items) {
            val time = format.parse(item.at.take(23))!!.time
            if (time > now) {
                pending.put(item.json())
                if (time < wakeAt) {
                    wakeAt = time
                    ring = item.ring
                } else if (time == wakeAt && item.ring) {
                    ring = true
                }
            } else {
                // Only catch up already scheduled events, never old entries
                // first downloaded from OSS or a completed event restored late.
                if (previous[item.id]?.at == item.at && now - time < 60 * MINUTE) {
                    due.add(item to time)
                }
                // A sync refresh keeps an alert on screen only if the event
                // (including title, mode and local fire time) still matches.
                val shown = active[item.id]
                if (shown?.extras?.getString(ALERT_SPEC) == item.json().toString()) {
                    active.remove(item.id)
                }
            }
        }

        // The broadcast and sync job serialize here. Claim a batch before
        // showing it so a second delivery cannot ring the same batch twice.
        val next = pending.toString()
        if (next != saved) check(storage.edit().putString("queue", next).commit())
        active.keys.forEach { notifications.cancel(it, ALERT_ID) }
        val enabled = notifications.areNotificationsEnabled()
        schedule(app, if (enabled) wakeAt else Long.MAX_VALUE, ring)
        if (enabled && due.isNotEmpty()) {
            channels(notifications)
            // Put ringing notifications last so a simultaneous normal message
            // doesn't cut off the alarm sound.
            for ((item, time) in due.sortedBy { it.first.ring }) {
                notify(app, notifications, item, time, item.ring && now - time < 5 * MINUTE)
            }
        }
    }

    private fun schedule(app: Context, wakeAt: Long, ring: Boolean) {
        val alarms = app.getSystemService(AlarmManager::class.java)!!
        val intent = Intent(app, ReminderReceiver::class.java).setAction(WAKE)
        val precise = PendingIntent.getBroadcast(app, 0, intent, FLAGS)
        val fallback = PendingIntent.getBroadcast(app, 1, intent, FLAGS)
        if (wakeAt == Long.MAX_VALUE) {
            alarms.cancel(precise)
            alarms.cancel(fallback)
            return
        }
        // Revoking exact-alarm access kills our process and removes all exact
        // alarms. The single inexact backup remains, and is canceled/replaced
        // as soon as the scheduled batch is claimed.
        val allowed = exact(alarms)
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,
            if (allowed) wakeAt + MINUTE else wakeAt, fallback)
        if (!allowed) {
            alarms.cancel(precise)
            return
        }
        if (ring) {
            val show = PendingIntent.getActivity(app, 0, Intent(app, MainActivity::class.java), FLAGS)
            alarms.setAlarmClock(AlarmManager.AlarmClockInfo(wakeAt, show), precise)
        } else {
            alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, wakeAt, precise)
        }
    }

    private val audio = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ALARM)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()

    private fun channels(manager: NotificationManager) {
        if (Build.VERSION.SDK_INT < 26) return
        manager.createNotificationChannel(NotificationChannel(
            NOTICE, "日程通知", NotificationManager.IMPORTANCE_HIGH
        ))
        manager.createNotificationChannel(NotificationChannel(
            RING, "日程闹钟", NotificationManager.IMPORTANCE_HIGH
        ).apply {
            setSound(Settings.System.DEFAULT_ALARM_ALERT_URI, audio)
            enableVibration(true)
        })
    }

    @Suppress("DEPRECATION")
    private fun notify(
        app: Context, manager: NotificationManager, item: Reminder, time: Long, ring: Boolean
    ) {
        val launch = Intent(app, MainActivity::class.java).setAction(OPEN)
            .addCategory("entry.${item.id}").putExtra("entry", item.id)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(app, if (ring) RING else NOTICE)
        } else {
            Notification.Builder(app).setPriority(Notification.PRIORITY_HIGH).apply {
                if (ring) setSound(Settings.System.DEFAULT_ALARM_ALERT_URI, audio)
                else setDefaults(Notification.DEFAULT_SOUND)
            }
        }
        builder.setSmallIcon(R.drawable.ic_reminder)
            .setCategory(if (ring) Notification.CATEGORY_ALARM else Notification.CATEGORY_REMINDER)
            .setContentTitle(item.title)
            .setContentText(item.body)
            .setWhen(time)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setAutoCancel(true)
            .setContentIntent(PendingIntent.getActivity(app, 0, launch, FLAGS))
        if (ring) {
            val stop = Intent(app, ReminderReceiver::class.java).setAction(STOP)
                .addCategory("entry.${item.id}").putExtra("entry", item.id)
            builder.addAction(Notification.Action.Builder(
                Icon.createWithResource(app, R.drawable.ic_reminder), "停止响铃",
                PendingIntent.getBroadcast(app, 0, stop, FLAGS)
            ).build())
            if (Build.VERSION.SDK_INT >= 26) builder.setTimeoutAfter(MINUTE)
        }
        val notification = builder.build()
        notification.extras.putString(ALERT_SPEC, item.json().toString())
        if (ring && Build.VERSION.SDK_INT >= 26) {
            notification.flags = notification.flags or Notification.FLAG_INSISTENT
        }
        manager.notify(item.id, ALERT_ID, notification)
    }
}

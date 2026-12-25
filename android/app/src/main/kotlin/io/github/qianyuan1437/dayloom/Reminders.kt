package io.github.qianyuan1437.dayloom

import android.app.AlarmManager
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executors

private const val TEST_WAKE = "io.github.qianyuan1437.dayloom.TEST_WAKE"
private const val TEST_DISMISS = "io.github.qianyuan1437.dayloom.TEST_DISMISS"
private const val TEST_ID = 1440
private const val TEST_TAG = "alarm_test"
private const val WAKE = "io.github.qianyuan1437.dayloom.WAKE"
private const val SNOOZE = "io.github.qianyuan1437.dayloom.SNOOZE"
private const val TOKEN = "dayloom.delivery"
private const val STOP = "io.github.qianyuan1437.dayloom.STOP"
private const val ALERT_ID = 1439
private const val ALERT_SPEC = "dayloom.alert"
private const val NOTICE = "dayloom_reminders"

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        Reminders.worker.execute {
            try {
                when (intent.action) {
                    STOP, SNOOZE -> Reminders.respond(context, intent, intent.action == SNOOZE)
                    TEST_DISMISS -> Reminders.dismissTest(context, intent)
                    TEST_WAKE -> Reminders.restoreTest(context)
                    WAKE -> Reminders.reconcile(context)
                    else -> {
                        // Reboot, upgrade, clock change or restored exact access.
                        Reminders.reconcile(context)
                        Reminders.restoreTest(context)
                    }
                }
            } finally {
                pending.finish()
            }
        }
    }
}

internal data class Reminder(
    val id: String,
    val at: String,
    val title: String,
    val body: String,
    val ring: Boolean,
    val snooze: Int,
    val until: Long = 0,
    val test: Boolean = false,
) {
    fun json() = JSONObject().put("id", id).put("at", at)
        .put("title", title).put("body", body).put("ring", ring).put("snooze", snooze)
        .apply { if (until > 0) put("until", until) }

    companion object {
        fun read(row: JSONObject) = Reminder(row.getString("id"), row.getString("at"),
            row.getString("title"), row.getString("body"), row.getBoolean("ring"),
            row.optInt("snooze", 10), row.optLong("until"))
    }
}

internal object Reminders {
    const val OPEN = "io.github.qianyuan1437.dayloom.OPEN"
    val worker = Executors.newSingleThreadExecutor()
    private const val FLAGS = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    private const val MINUTE = 60_000L

    private fun exact(alarms: AlarmManager) =
        Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()

    fun status(app: Context): Map<String, Any> = mapOf(
        "testUntil" to testUntil(app),
        "ringtone" to AlarmTone.label(app),
        "customRingtone" to AlarmTone.custom(app),
        "fullScreen" to (Build.VERSION.SDK_INT < 34 ||
            app.getSystemService(NotificationManager::class.java)!!.canUseFullScreenIntent()),
        "notifications" to app.getSystemService(NotificationManager::class.java)!!.areNotificationsEnabled(),
        "exact" to exact(app.getSystemService(AlarmManager::class.java)!!),
    )

    // Both screens and action buttons must belong to the current delivery.
    // A late click from an older alarm cannot stop or resurrect a changed one.
    fun active(app: Context, intent: Intent): Reminder? {
        val token = intent.getStringExtra(TOKEN) ?: return null
        val post = app.getSystemService(NotificationManager::class.java)!!.activeNotifications
            .firstOrNull { (it.id == ALERT_ID || it.id == TEST_ID) && it.notification.extras.getString(TOKEN) == token }
            ?: return null
        return Reminder.read(JSONObject(post.notification.extras.getString(ALERT_SPEC) ?: return null))
            .copy(test = post.id == TEST_ID)
    }

    fun respond(app: Context, intent: Intent, snooze: Boolean) {
        val alert = active(app, intent) ?: return
        if (alert.test) {
            if (snooze) startTest(app, alert.snooze * MINUTE, alert.snooze)
            else cancelTest(app)
            return
        }
        if (snooze) {
            val delayed = alert.copy(until = System.currentTimeMillis() + alert.snooze * MINUTE)
            reconcile(app, delayed = delayed)
        }
        app.getSystemService(NotificationManager::class.java)!!.cancel(alert.id, ALERT_ID)
    }

    // Test alarms share rendering and sound only. The schedule, notification
    // ID, dismissal token and storage never depend on user-controlled entry IDs.
    private fun testPrefs(app: Context) =
        app.getSharedPreferences("dayloom_alarm_test", Context.MODE_PRIVATE)

    fun testUntil(app: Context): Long {
        val prefs = testPrefs(app)
        val until = prefs.getLong("until", 0)
        if (until >= 0) return until
        // Posting is asynchronous. Allow System UI a moment to publish the
        // notification, then use the OS record to detect dismissal or timeout.
        if (System.currentTimeMillis() - prefs.getLong("posted", 0) in 0..1500L) return -1
        val notifications = app.getSystemService(NotificationManager::class.java)!!
        return if (notifications.activeNotifications.any { it.id == TEST_ID }) -1 else 0
    }

    fun cancelTest(app: Context) {
        check(testPrefs(app).edit().clear().commit())
        schedule(app, Long.MAX_VALUE, true, TEST_WAKE)
        app.getSystemService(NotificationManager::class.java)!!.cancel(TEST_TAG, TEST_ID)
        ReminderChannel.testChanged(0)
    }

    fun dismissTest(app: Context, intent: Intent) {
        val token = intent.getStringExtra(TOKEN) ?: return
        if (testPrefs(app).getString(TOKEN, null) == token) cancelTest(app)
    }

    fun startTest(app: Context, delay: Long, minutes: Int) {
        check(app.getSystemService(NotificationManager::class.java)!!.areNotificationsEnabled())
        val until = System.currentTimeMillis() + delay
        check(testPrefs(app).edit().clear().putLong("until", until).putInt("snooze", minutes).commit())
        val manager = app.getSystemService(NotificationManager::class.java)!!
        if (delay > 0) manager.cancel(TEST_TAG, TEST_ID)
        restoreTest(app)
    }

    fun restoreTest(app: Context) {
        val prefs = testPrefs(app)
        val until = prefs.getLong("until", 0)
        if (until <= 0) return
        val manager = app.getSystemService(NotificationManager::class.java)!!
        val now = System.currentTimeMillis()
        if (!manager.areNotificationsEnabled() || now - until > 5 * MINUTE) {
            cancelTest(app)
        } else if (until > now) {
            schedule(app, until, true, TEST_WAKE)
            ReminderChannel.testChanged(until)
        } else {
            // Keep a real alarm audible if the two happen to coincide.
            if (manager.activeNotifications.any {
                    it.id == ALERT_ID && it.notification.category == Notification.CATEGORY_ALARM
                }) {
                cancelTest(app)
                return
            }
            val test = Reminder(TEST_TAG, "", "测试闹钟", "仅在本机测试，不会创建日程",
                true, prefs.getInt("snooze", 10), test = true)
            val token = UUID.randomUUID().toString()
            check(prefs.edit().putLong("until", -1).putString(TOKEN, token).putLong("posted", now).commit())
            schedule(app, Long.MAX_VALUE, true, TEST_WAKE)
            notify(app, manager, test, until, true, token)
            ReminderChannel.testChanged(-1)
            ReminderChannel.checkExpiry(app.applicationContext, MINUTE + 1000)
        }
    }

    // One queue, not one alarm per event. Store local clock strings and reparse
    // in the current time zone on every pass. Records are private to this app.
    fun reconcile(app: Context, replacement: List<*>? = null, delayed: Reminder? = null) {
        val storage = app.getSharedPreferences("dayloom_alarms", Context.MODE_PRIVATE)
        val saved = storage.getString("queue", "[]")!!
        val array = JSONArray(saved)
        val previous = (0 until array.length()).associate { index ->
            val item = Reminder.read(array.getJSONObject(index))
            item.id to item
        }.toMutableMap()
        if (delayed != null) previous[delayed.id] = delayed
        val items = replacement?.map { raw ->
            val row = raw as Map<*, *>
            Reminder(row["id"] as String, row["at"] as String, row["title"] as String,
                row["body"] as String, row["ring"] as Boolean,
                (row["snooze"] as? Int)?.takeIf { it in listOf(5, 10, 15, 30) } ?: 10)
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
        for (source in items) {
            val old = previous[source.id]
            // The original trigger remains the identity. An absolute deadline
            // keeps a snooze relative, even if the user changes time zones.
            val keepDelay = old != null && source.ring && old.ring &&
                old.at == source.at && old.body == source.body
            val item = if (keepDelay) source.copy(until = old!!.until) else source
            val time = if (item.until > 0) item.until else format.parse(item.at.take(23))!!.time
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
                if (old?.at == item.at && old.until == item.until && now - time < 60 * MINUTE) {
                    due.add(item to time)
                }
                // A sync refresh keeps an alert on screen only if the event
                // (including title, mode and local fire time) still matches.
                val shown = active[item.id]
                val current = shown?.extras?.getString(ALERT_SPEC)
                if (current != null && Reminder.read(JSONObject(current)).copy(until = 0) == item.copy(until = 0)) {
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
            if (Build.VERSION.SDK_INT >= 26) {
                notifications.createNotificationChannel(NotificationChannel(
                    NOTICE, "日程通知", NotificationManager.IMPORTANCE_HIGH
                ))
            }
            if (due.any { it.first.ring } && testUntil(app) == -1L) cancelTest(app)
            // Put ringing notifications last so a simultaneous normal message
            // doesn't cut off the alarm sound.
            for ((item, time) in due.sortedBy { it.first.ring }) {
                notify(app, notifications, item, time, item.ring && now - time < 5 * MINUTE)
            }
        }
    }

    private fun schedule(app: Context, wakeAt: Long, ring: Boolean, action: String = WAKE) {
        val alarms = app.getSystemService(AlarmManager::class.java)!!
        val intent = Intent(app, ReminderReceiver::class.java).setAction(action)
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

    @Suppress("DEPRECATION")
    private fun notify(
        app: Context, manager: NotificationManager, item: Reminder, time: Long, ring: Boolean,
        token: String = UUID.randomUUID().toString(),
    ) {
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(app, if (ring) AlarmTone.channel(app, manager) else NOTICE)
        } else {
            Notification.Builder(app).setPriority(Notification.PRIORITY_HIGH).apply {
                if (ring) setSound(AlarmTone.uri(app), AlarmTone.audio)
                else setDefaults(Notification.DEFAULT_SOUND)
            }
        }
        val guard = app.getSystemService(KeyguardManager::class.java)!!
        val hide = ring && !item.test && guard.isDeviceSecure && guard.isKeyguardLocked
        builder.setSmallIcon(R.drawable.ic_reminder)
            .setCategory(if (ring) Notification.CATEGORY_ALARM else Notification.CATEGORY_REMINDER)
            .setContentTitle(if (hide) "日程闹钟" else item.title)
            .setContentText(if (hide) "解锁后查看日程详情" else item.body)
            .setWhen(time)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
        if (!item.test) {
            val launch = Intent(app, MainActivity::class.java).setAction(OPEN)
                .addCategory("entry.${item.id}").putExtra("entry", item.id)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            builder.setAutoCancel(true).setContentIntent(PendingIntent.getActivity(app, 0, launch, FLAGS))
        }
        if (ring) {
            fun action(name: String, label: String, icon: Int) {
                val target = Intent(app, ReminderReceiver::class.java).setAction(name)
                    .addCategory(token).putExtra(TOKEN, token)
                builder.addAction(Notification.Action.Builder(
                    Icon.createWithResource(app, icon), label,
                    PendingIntent.getBroadcast(app, 0, target, FLAGS)
                ).build())
            }
            action(STOP, "停止响铃", android.R.drawable.ic_media_pause)
            action(SNOOZE, "${item.snooze} 分钟后提醒", R.drawable.ic_reminder)
            val screen = Intent(app, AlarmActivity::class.java).addCategory(token).putExtra(TOKEN, token)
            // Android 14+ suppresses the launch without full-screen access but
            // still presents the high-priority notification with both actions.
            val openAlarm = PendingIntent.getActivity(app, 0, screen, FLAGS)
            builder.setFullScreenIntent(openAlarm, true)
            if (item.test) {
                val dismiss = Intent(app, ReminderReceiver::class.java).setAction(TEST_DISMISS)
                    .addCategory(token).putExtra(TOKEN, token)
                builder.setContentIntent(openAlarm)
                    .setDeleteIntent(PendingIntent.getBroadcast(app, 0, dismiss, FLAGS))
            }
            if (Build.VERSION.SDK_INT >= 26) builder.setTimeoutAfter(MINUTE)
        }
        val notification = builder.build()
        notification.extras.putString(TOKEN, token)
        notification.extras.putString(ALERT_SPEC, item.json().toString())
        if (ring && Build.VERSION.SDK_INT >= 26) {
            notification.flags = notification.flags or Notification.FLAG_INSISTENT
        }
        manager.notify(item.id, if (item.test) TEST_ID else ALERT_ID, notification)
    }
}

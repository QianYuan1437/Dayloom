package io.github.qianyuan1437.dayloom

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// A sync job can start the engine before any activity exists. Only user actions
// require a visible activity. The engine owns the queue even in a cold job.
internal object ReminderChannel {
    private const val REQUEST = 1438
    private val main = Handler(Looper.getMainLooper())
    private var activity: MainActivity? = null
    private var channel: MethodChannel? = null
    private var asking: MethodChannel.Result? = null
    private var ready = false
    private var pendingId: String? = null

    fun install(app: Context, engine: FlutterEngine) {
        val bridge = MethodChannel(engine.dartExecutor, "dayloom/reminders")
        channel = bridge
        bridge.setMethodCallHandler { call, reply ->
            ready = true
            dispatchOpen()
            try {
                when (call.method) {
                    "status" -> reply.success(Reminders.status(app))
                    "replace", "testAlarm", "cancelTest" -> {
                        Reminders.worker.execute {
                            val ok = runCatching {
                                when (call.method) {
                                    "replace" -> Reminders.reconcile(app, call.arguments as List<*>)
                                    "testAlarm" -> {
                                        val seconds = call.argument<Int>("seconds") ?: 10
                                        require(seconds == 10 || seconds == 0)
                                        val snooze = call.argument<Int>("snooze")
                                            ?.takeIf { it in listOf(5, 10, 15, 30) } ?: 10
                                        Reminders.startTest(app, seconds * 1000L, snooze)
                                    }
                                    else -> Reminders.cancelTest(app)
                                }
                            }.isSuccess
                            main.post {
                                if (channel === bridge) {
                                    if (ok) reply.success(Reminders.status(app))
                                    else reply.error("scheduling", "无法更新系统提醒", null)
                                }
                            }
                        }
                    }
                    "pickRingtone" -> AlarmTone.pick(requireNotNull(activity), reply)
                    "resetRingtone" -> AlarmTone.reset(app, reply)
                    "request" -> request(app, reply)
                    "settings" -> {
                        val host = requireNotNull(activity)
                        val target = Uri.parse("package:${app.packageName}")
                        val intent = when {
                            call.arguments == "fullScreen" && Build.VERSION.SDK_INT >= 34 ->
                                Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, target)
                            call.arguments == "exact" && Build.VERSION.SDK_INT >= 31 ->
                                Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, target)
                            Build.VERSION.SDK_INT >= 26 ->
                                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                    .putExtra(Settings.EXTRA_APP_PACKAGE, app.packageName)
                            else -> Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, target)
                        }
                        runCatching { host.startActivity(intent) }.getOrElse {
                            host.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, target))
                        }
                        reply.success(Reminders.status(app))
                    }
                    else -> reply.notImplemented()
                }
            } catch (_: Exception) {
                asking = null
                reply.error("permission", "无法打开系统提醒设置", null)
            }
        }
    }

    fun testChanged(until: Long) {
        main.post { if (ready) channel?.invokeMethod("testState", until) }
    }

    fun checkExpiry(app: Context, delay: Long) {
        main.postDelayed({ if (ready) testChanged(Reminders.testUntil(app)) }, delay)
    }

    private fun request(app: Context, reply: MethodChannel.Result) {
        val host = activity
        if (host != null && asking == null && Build.VERSION.SDK_INT >= 33 &&
            host.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED
        ) {
            asking = reply
            host.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST)
        } else {
            reply.success(Reminders.status(app))
        }
    }

    fun onPermissionResult(host: MainActivity, requestCode: Int) {
        if (requestCode != REQUEST) return
        val result = asking ?: return
        asking = null
        val app = host.applicationContext
        Reminders.worker.execute { Reminders.reconcile(app) }
        result.success(Reminders.status(app))
    }

    fun attach(host: MainActivity) {
        activity = host
        open(host.intent)
    }

    fun open(intent: Intent) {
        if (intent.action != Reminders.OPEN) return
        pendingId = intent.getStringExtra("entry")
        intent.removeExtra("entry")
        dispatchOpen()
    }

    private fun dispatchOpen() {
        val id = pendingId ?: return
        if (!ready) return
        pendingId = null
        channel?.invokeMethod("open", id)
    }

    fun detach(host: MainActivity) {
        if (activity !== host) return
        AlarmTone.detach(host)
        activity = null
        onPermissionResult(host, REQUEST)
    }

    fun release() {
        channel?.setMethodCallHandler(null)
        channel = null
        ready = false
        pendingId = null
    }
}

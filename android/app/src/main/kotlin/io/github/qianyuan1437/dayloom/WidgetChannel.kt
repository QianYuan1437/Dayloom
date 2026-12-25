package io.github.qianyuan1437.dayloom

import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

/** Shares the one calendar writer with the activity and background scheduler. */
internal object WidgetChannel {
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var ready = false
    private val waiting = mutableListOf<() -> Unit>()

    fun install(app: Context, engine: FlutterEngine) {
        val bridge = MethodChannel(engine.dartExecutor, "dayloom/widget")
        channel = bridge
        val manager = AppWidgetManager.getInstance(app)
        fun supported() = Build.VERSION.SDK_INT >= 26 && manager.isRequestPinAppWidgetSupported
        fun status() = mapOf("pinned" to TodoWidget.ids(app).isNotEmpty(), "supported" to supported())

        bridge.setMethodCallHandler { call, reply ->
            when (call.method) {
                "update" -> {
                    val data = JSONObject(call.arguments as Map<*, *>)
                    TodoWidget.worker.execute {
                        val result = runCatching { TodoWidget.render(app, data) }
                        main.post {
                            if (channel !== bridge) return@post
                            if (result.isSuccess) reply.success(status())
                            else reply.error("widget", "无法更新桌面待办", null)
                            ready = true
                            // Reply before dispatching a completion: Dart may await
                            // the update it initiated while handling that action.
                            val pending = waiting.toList()
                            waiting.clear()
                            pending.forEach { it() }
                        }
                    }
                }
                "status" -> reply.success(status())
                "pin" -> {
                    val requested = Build.VERSION.SDK_INT >= 26 && runCatching {
                        supported() && manager.requestPinAppWidget(
                            ComponentName(app, TodoWidget::class.java), null, null
                        )
                    }.getOrDefault(false)
                    reply.success(mapOf("requested" to requested))
                }
                else -> reply.notImplemented()
            }
        }
    }

    fun release() {
        channel?.setMethodCallHandler(null)
        channel = null
        ready = false
        waiting.clear()
    }

    private fun whenReady(action: () -> Unit) {
        if (ready) action() else waiting.add(action)
    }

    fun open(intent: Intent) {
        val action = when (intent.action) {
            TodoWidget.ADD -> "add"
            TodoWidget.TODAY -> "today"
            TodoWidget.OPEN -> "open"
            else -> return
        }
        val args = if (action == "open") entry(intent) else null
        intent.action = null
        intent.data = null
        whenReady { channel?.invokeMethod(action, args) }
    }

    fun entry(intent: Intent) = mapOf(
        "id" to intent.getStringExtra("id"),
        "modified" to intent.getLongExtra("modified", 0)
    )

    // goAsync owns this receiver until Dart has saved the change, rescheduled
    // alarms and published its new snapshot. Don't start a second Flutter engine.
    fun wake(app: Context, pending: BroadcastReceiver.PendingResult, complete: Intent?) {
        main.post {
            var active = true
            var acquired = false
            fun finish(ok: Boolean) {
                if (!active) return
                active = false
                if (!ok && complete != null) {
                    Toast.makeText(app, "待办已变更或暂不可用，请打开日程查看", Toast.LENGTH_SHORT).show()
                }
                pending.finish()
                if (acquired) main.post { SyncRuntime.release() }
            }
            main.postDelayed({ finish(false) }, 8500)
            runCatching {
                SyncRuntime.acquire(app)
                acquired = true
                val cold = !ready
                whenReady {
                    if (!active) return@whenReady
                    if (complete == null && cold) {
                        finish(true)
                    } else {
                        val method = if (complete == null) "refresh" else "complete"
                        channel?.invokeMethod(method, complete?.let(::entry), object : MethodChannel.Result {
                            override fun success(result: Any?) = finish(result == true)
                            override fun error(code: String, message: String?, details: Any?) = finish(false)
                            override fun notImplemented() = finish(false)
                        })
                    }
                }
            }.onFailure { finish(false) }
        }
    }
}

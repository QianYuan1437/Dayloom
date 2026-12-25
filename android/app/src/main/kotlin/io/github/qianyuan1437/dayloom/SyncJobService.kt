package io.github.qianyuan1437.dayloom

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeUnit

private const val SYNC_JOB_ID = 1437
private const val CHANNEL = "dayloom/background_sync"

// The activity and the scheduler use the same isolate, even when the user
// opens Dayloom during a job. There is only one in-memory calendar and writer.
// Android dispatches both lifecycle callbacks and channel calls on main.
internal object SyncRuntime {
    private var engine: FlutterEngine? = null
    private var owners = 0

    fun acquire(context: Context): FlutterEngine {
        val app = context.applicationContext
        val current = engine ?: FlutterEngine(app).also {
            MethodChannel(it.dartExecutor, CHANNEL).setMethodCallHandler { call, reply ->
                if (call.method == "schedule") {
                    val minutes = call.arguments as Int
                    reply.success(runCatching { schedule(app, minutes) }.getOrDefault(false))
                } else {
                    reply.notImplemented()
                }
            }
            ReminderChannel.install(app, it)
            WidgetChannel.install(app, it)
            it.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
            engine = it
        }
        owners++
        return current
    }

    fun release() {
        if (--owners == 0) {
            WidgetChannel.release()
            ReminderChannel.release()
            engine?.destroy()
            engine = null
        }
    }

    private fun schedule(context: Context, minutes: Int): Boolean {
        val jobs = context.getSystemService(JobScheduler::class.java) ?: return false
        if (minutes == 0) {
            jobs.cancel(SYNC_JOB_ID)
            return true
        }
        val interval = TimeUnit.MINUTES.toMillis(minutes.coerceAtLeast(15).toLong())
        // Replacing an existing job restarts its timer and stops any active run.
        if (jobs.getPendingJob(SYNC_JOB_ID)?.intervalMillis == interval) return true
        val service = ComponentName(context, SyncJobService::class.java)
        val job = JobInfo.Builder(SYNC_JOB_ID, service)
            .setPeriodic(interval)
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setPersisted(true)
            .build()
        return jobs.schedule(job) == JobScheduler.RESULT_SUCCESS
    }
}

class SyncJobService : JobService() {
    private val handler = Handler(Looper.getMainLooper())
    private var active: JobParameters? = null
    private var attached = false

    override fun onStartJob(params: JobParameters): Boolean {
        active = params
        handler.post {
            if (active !== params) return@post
            // Also bound the wait if local storage could not be opened.
            handler.postDelayed({ complete(params, true) }, 120_000)
            try {
                val engine = SyncRuntime.acquire(this)
                attached = true
                // Flutter buffers the first call until Dart has loaded the
                // planner and credentials and installed its method handler.
                MethodChannel(engine.dartExecutor, CHANNEL).invokeMethod(
                    "sync", null,
                    object : MethodChannel.Result {
                        override fun success(result: Any?) = complete(params, result != true)
                        override fun error(code: String, message: String?, details: Any?) =
                            complete(params, true)
                        override fun notImplemented() = complete(params, true)
                    }
                )
            } catch (_: RuntimeException) {
                complete(params, true)
            }
        }
        return true
    }

    private fun complete(params: JobParameters, retry: Boolean) {
        if (active !== params) return
        jobFinished(params, retry)
        detach()
    }

    override fun onStopJob(params: JobParameters): Boolean {
        detach()
        return true
    }

    private fun detach() {
        active = null
        handler.removeCallbacksAndMessages(null)
        if (attached) {
            attached = false
            SyncRuntime.release()
        }
    }
}

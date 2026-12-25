package io.github.qianyuan1437.dayloom

import android.content.Context
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine =
        SyncRuntime.acquire(context).also {
            ReminderChannel.attach(this)
            WidgetChannel.open(intent)
        }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        ReminderChannel.open(intent)
        WidgetChannel.open(intent)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!AlarmTone.onResult(this, requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        ReminderChannel.onPermissionResult(this, requestCode)
    }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onDestroy() {
        ReminderChannel.detach(this)
        super.onDestroy()
        SyncRuntime.release()
    }
}

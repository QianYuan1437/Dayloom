package io.github.qianyuan1437.dayloom

import android.app.Activity
import android.app.AlertDialog
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.drawable.GradientDrawable
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.provider.Settings
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/** The device owns this preference. Never put a content URI in a synced entry. */
internal object AlarmTone {
    private const val SYSTEM = 14391
    private const val FILE = 14392
    private const val DEFAULT_CHANNEL = "dayloom_alarms"
    private const val DEFAULT_NAME = "系统默认铃声"
    private var picking: MethodChannel.Result? = null
    private val main = Handler(Looper.getMainLooper())
    val audio = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ALARM)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()

    private fun prefs(app: Context) = app.getSharedPreferences("dayloom_alarms", Context.MODE_PRIVATE)
    fun label(app: Context) = prefs(app).getString("toneName", DEFAULT_NAME) ?: DEFAULT_NAME
    fun custom(app: Context) = prefs(app).contains("tone")
    fun uri(app: Context): Uri = prefs(app).getString("tone", null)?.let(Uri::parse)
        ?: Settings.System.DEFAULT_ALARM_ALERT_URI

    fun pick(host: MainActivity, result: MethodChannel.Result) {
        if (picking != null) {
            result.error("busy", "正在选择铃声", null)
            return
        }
        picking = result
        val dark = host.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
            Configuration.UI_MODE_NIGHT_YES
        val theme = if (dark) android.R.style.Theme_Material_Dialog_Alert
            else android.R.style.Theme_Material_Light_Dialog_Alert
        val dialog = AlertDialog.Builder(host, theme)
            .setTitle("选择闹钟铃声")
            .setItems(arrayOf("系统闹钟铃声", "本地音频文件")) { _, which ->
                val intent = if (which == 0) {
                    Intent(RingtoneManager.ACTION_RINGTONE_PICKER)
                        .putExtra(RingtoneManager.EXTRA_RINGTONE_TYPE, RingtoneManager.TYPE_ALARM)
                        .putExtra(RingtoneManager.EXTRA_RINGTONE_TITLE, "选择闹钟铃声")
                        .putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, false)
                        .putExtra(RingtoneManager.EXTRA_RINGTONE_EXISTING_URI, uri(host))
                        .putExtra(RingtoneManager.EXTRA_RINGTONE_DEFAULT_URI, Settings.System.DEFAULT_ALARM_ALERT_URI)
                } else {
                    Intent(Intent.ACTION_OPEN_DOCUMENT).setType("audio/*")
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                }
                runCatching { host.startActivityForResult(intent, if (which == 0) SYSTEM else FILE) }
                    .onFailure {
                        picking = null
                        result.error("picker", "无法打开系统选择器，请尝试另一种方式", null)
                    }
            }
            .setNegativeButton("取消") { _, _ -> cancel(host) }
            .setOnCancelListener { cancel(host) }
            .show()
        val density = host.resources.displayMetrics.density
        val inset = (8 * density).toInt()
        dialog.window?.setBackgroundDrawable(GradientDrawable().apply {
            setColor(if (dark) 0xff1b2927.toInt() else 0xfff6fbf9.toInt())
            cornerRadius = 24 * density
        })
        dialog.window?.decorView?.setPadding(inset, inset, inset, inset)
        dialog.window?.decorView?.clipToOutline = true
        dialog.getButton(AlertDialog.BUTTON_NEGATIVE).setTextColor(
            if (dark) 0xff8de9cb.toInt() else 0xff126b5a.toInt()
        )
    }

    private fun cancel(host: MainActivity) {
        val result = picking ?: return
        picking = null
        result.success(Reminders.status(host))
    }

    fun detach(host: MainActivity) {
        if (!host.isChangingConfigurations) cancel(host)
    }

    @Suppress("DEPRECATION")
    fun onResult(host: MainActivity, code: Int, status: Int, intent: Intent?): Boolean {
        if (code != FILE && code != SYSTEM) return false
        val result = picking ?: return true
        picking = null
        val selected = if (code == FILE) intent?.data
            else intent?.getParcelableExtra<Uri>(RingtoneManager.EXTRA_RINGTONE_PICKED_URI)
        if (status != Activity.RESULT_OK || selected == null) {
            result.success(Reminders.status(host))
        } else {
            save(host.applicationContext, selected.takeUnless(RingtoneManager::isDefault), code == FILE, result)
        }
        return true
    }

    fun reset(app: Context, reply: MethodChannel.Result) = save(app, null, false, reply)

    private fun save(app: Context, selected: Uri?, file: Boolean, result: MethodChannel.Result) {
        Reminders.worker.execute {
            val resolver = app.contentResolver
            val old = uri(app)
            val success = runCatching {
                if (selected != null) {
                    require(selected.scheme == "content")
                    if (file) resolver.takePersistableUriPermission(selected, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    resolver.openAssetFileDescriptor(selected, "r").use { requireNotNull(it) }
                }
                val name = selected?.let {
                    if (file) resolver.query(it, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                        ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
                    else RingtoneManager.getRingtone(app, it)?.getTitle(app)
                }
                check(prefs(app).edit().putString("tone", selected?.toString())
                    .putString("toneName", if (selected == null) null else name ?: "自选铃声").commit())
            }.isSuccess
            val release = if (success) old else selected
            if (release != null && old != selected && !RingtoneManager.isDefault(release)) {
                runCatching { resolver.releasePersistableUriPermission(release, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            }
            main.post {
                if (success) result.success(Reminders.status(app))
                else result.error("ringtone", "无法读取该音频，请重新选择", null)
            }
        }
    }

    // A channel's sound is immutable. Reuse one stable ID per selected URI
    // so re-selecting the same sound respects the user's system settings.
    fun channel(app: Context, manager: NotificationManager): String {
        val chosen = uri(app)
        val sound = if (!custom(app) || runCatching {
            app.contentResolver.openAssetFileDescriptor(chosen, "r").use { requireNotNull(it) }
        }.isSuccess) chosen else Settings.System.DEFAULT_ALARM_ALERT_URI
        if (Build.VERSION.SDK_INT < 26) return DEFAULT_CHANNEL
        val id = if (RingtoneManager.isDefault(sound)) DEFAULT_CHANNEL
            else DEFAULT_CHANNEL + "_" + UUID.nameUUIDFromBytes(sound.toString().toByteArray())
        fun create(key: String, source: Uri): String {
            manager.createNotificationChannel(NotificationChannel(
                key, if (key == DEFAULT_CHANNEL) "日程闹钟" else "日程闹钟 · ${label(app)}",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                setSound(source, audio)
                enableVibration(true)
            })
            return key
        }
        return try {
            create(id, sound)
        } catch (_: SecurityException) {
            // Some document providers give access only to this app, not System UI.
            create(DEFAULT_CHANNEL, Settings.System.DEFAULT_ALARM_ALERT_URI)
        }
    }
}

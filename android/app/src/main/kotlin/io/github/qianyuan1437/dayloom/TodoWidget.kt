package io.github.qianyuan1437.dayloom

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import java.util.concurrent.Executors

class TodoWidget : AppWidgetProvider() {
    companion object {
        private const val PREFIX = "io.github.qianyuan1437.dayloom.widget."
        const val ADD = PREFIX + "ADD"
        const val TODAY = PREFIX + "TODAY"
        const val OPEN = PREFIX + "OPEN"
        private const val COMPLETE = PREFIX + "COMPLETE"
        private const val PAGE = PREFIX + "PAGE"
        internal val worker = Executors.newSingleThreadExecutor()
        private var latest: JSONObject? = null

        fun ids(app: Context): IntArray = AppWidgetManager.getInstance(app)
            .getAppWidgetIds(ComponentName(app, TodoWidget::class.java))

        // Store only the widget snapshot while pinned, never notes or OSS credentials.
        internal fun render(app: Context, update: JSONObject? = null, event: Intent? = null): Boolean {
            val prefs = app.getSharedPreferences("desktop_todo", Context.MODE_PRIVATE)
            if (update != null) latest = update
            val ids = ids(app)
            if (ids.isEmpty()) {
                if (prefs.contains("snapshot")) prefs.edit().clear().commit()
                return false
            }
            val data = latest ?: prefs.getString("snapshot", null)?.let { JSONObject(it) } ?: JSONObject()
            val today = Calendar.getInstance()
            val format = SimpleDateFormat("yyyy-MM-dd", Locale.US)
            val key = format.format(today.time)
            val days = if (data.optInt("days") == 7) 7 else 1
            val dates = (0 until days).associate { offset ->
                val date = (today.clone() as Calendar).apply { add(Calendar.DAY_OF_MONTH, offset) }
                val label = when (offset) {
                    0 -> "今天"
                    1 -> "明天"
                    else -> SimpleDateFormat("EEE", Locale.CHINA).format(date.time)
                }
                format.format(date.time) to label
            }
            val items = data.optJSONArray("items")
            val rows = (0 until (items?.length() ?: 0)).mapNotNull { index ->
                items?.optJSONObject(index)?.takeIf { dates.containsKey(it.optString("day")) }
            }
            val date = SimpleDateFormat("M月d日  EEE", Locale.CHINA).format(today.time)
            val card = Card(app, data, rows, date, dates)
            val manager = AppWidgetManager.getInstance(app)
            val edit = prefs.edit()
            if (update != null || !prefs.contains("snapshot")) edit.putString("snapshot", data.toString())
            if (event?.action == AppWidgetManager.ACTION_APPWIDGET_DELETED) {
                val id = event.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, -1)
                edit.remove("page$id")
            }
            val current = key == prefs.getString("date", "")
            for (id in ids) {
                val page = when {
                    event?.action == PAGE && event.getIntExtra("widget", -1) == id -> event.getIntExtra("page", 0)
                    current -> prefs.getInt("page$id", 0)
                    else -> 0
                }.coerceIn(0, (rows.size - 1).coerceAtLeast(0))
                edit.putInt("page$id", page)
                val options = manager.getAppWidgetOptions(id)
                @Suppress("DEPRECATION")
                val sizes = if (Build.VERSION.SDK_INT >= 31)
                    options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
                    else null
                val views = if (Build.VERSION.SDK_INT >= 31 && !sizes.isNullOrEmpty()) {
                    RemoteViews(sizes.take(8).associateWith {
                        card.layout(id, page, it.width.toInt(), it.height.toInt())
                    })
                } else {
                    card.layout(id, page, options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 270),
                        options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 150))
                }
                manager.updateAppWidget(id, views)
            }
            check(edit.putString("date", key).commit())
            return data.optString("today") != key
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext
        val pending = goAsync()
        if (intent.action == COMPLETE) {
            WidgetChannel.wake(app, pending, intent)
            return
        }
        worker.execute {
            val stale = runCatching { render(app, event = intent) }.getOrDefault(false)
            if (stale) WidgetChannel.wake(app, pending, null) else pending.finish()
        }
    }

    private class Card(
        val app: Context,
        val data: JSONObject,
        val items: List<JSONObject>,
        val date: String,
        val dates: Map<String, String>
    ) {
        private val dark = data.optBoolean("dark", false)
        private val ink = Color.parseColor(if (dark) "#F1F8F5" else "#122D27")
        private val muted = Color.parseColor(if (dark) "#C2D4D0" else "#405851")
        private val surface = Color.parseColor(if (dark) "#112522" else "#F5FBF9")
        private val accent = data.optInt("accent", 0xff146b59.toInt())
        private val week = dates.size > 1

        private fun action(method: String, item: JSONObject? = null, widget: Int = 0, page: Int = 0): PendingIntent {
            val receiver = method == COMPLETE || method == PAGE
            val intent = Intent(app, if (receiver) TodoWidget::class.java else MainActivity::class.java)
                .setAction(method)
            val uri = Uri.Builder().scheme("dayloom").authority("widget").appendPath(method)
            if (item != null) {
                val id = item.getString("id")
                val modified = item.getLong("modified")
                uri.appendPath(id).appendPath(modified.toString())
                intent.putExtra("id", id).putExtra("modified", modified)
            }
            if (method == PAGE) {
                uri.appendPath(widget.toString()).appendPath(page.toString())
                intent.putExtra("widget", widget).putExtra("page", page)
            }
            intent.data = uri.build()
            val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            if (receiver) return PendingIntent.getBroadcast(app, 0, intent, flags)
            intent.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            return PendingIntent.getActivity(app, 0, intent, flags)
        }

        fun layout(id: Int, requested: Int, width: Int, height: Int): RemoteViews {
            val factor = app.resources.configuration.fontScale.coerceAtLeast(1f)
            val space = height - 72
            val line = (if (week) 48 else 44) * factor
            val nav = items.size > (space / line).toInt().coerceAtLeast(1)
            val count = ((space - if (nav) 36 else 0) / line).toInt().coerceIn(1, 10)
            val pages = ((items.size + count - 1) / count).coerceAtLeast(1)
            val page = requested.coerceIn(0, pages - 1)
            val card = RemoteViews(app.packageName, R.layout.todo_widget)
            card.setInt(R.id.todo_back, "setColorFilter", surface)
            card.setInt(R.id.todo_back, "setImageAlpha", data.optInt("opacity", 78).coerceIn(0, 100) * 255 / 100)
            val title = if (week) "七日待办" else "今日待办"
            card.setTextViewText(R.id.todo_title, "$title  ·  ${items.size}")
            card.setTextColor(R.id.todo_title, ink)
            card.setTextViewText(R.id.todo_date, date)
            card.setTextColor(R.id.todo_date, muted)
            card.setOnClickPendingIntent(R.id.todo_home, action(TODAY))
            card.setOnClickPendingIntent(R.id.todo_add, action(ADD))
            card.setInt(R.id.todo_add, "setColorFilter", accent)
            card.setViewVisibility(R.id.todo_nav, if (pages > 1) View.VISIBLE else View.GONE)
            if (pages > 1) {
                card.setTextViewText(R.id.todo_page, "${page + 1}  /  $pages")
                listOf(R.id.todo_page, R.id.todo_prev, R.id.todo_next).forEach { card.setTextColor(it, muted) }
                card.setOnClickPendingIntent(R.id.todo_prev, action(PAGE, widget = id, page = (page + pages - 1) % pages))
                card.setOnClickPendingIntent(R.id.todo_next, action(PAGE, widget = id, page = (page + 1) % pages))
            }
            card.removeAllViews(R.id.todo_rows)
            if (items.isEmpty()) {
                val empty = RemoteViews(app.packageName, R.layout.todo_empty)
                empty.setTextColor(R.id.todo_empty, muted)
                empty.setTextViewText(R.id.todo_empty, if (data.has("today")) "暂无待办，点击添加" else "打开 Dayloom 查看日程")
                empty.setOnClickPendingIntent(R.id.todo_empty, action(if (data.has("today")) ADD else TODAY))
                card.addView(R.id.todo_rows, empty)
            }
            val visible = items.drop(page * count).take(count)
            for (item in visible) {
                val row = RemoteViews(app.packageName, R.layout.todo_row)
                val titleText = item.getString("title").take(180)
                val time = item.getString("time")
                val day = dates[item.getString("day")]
                val whenText = when {
                    !week -> time
                    width < 250 && height >= 155 -> "$day\n$time"
                    else -> "$day  $time"
                }
                row.setTextViewText(R.id.todo_label, titleText)
                row.setTextColor(R.id.todo_label, ink)
                row.setTextViewText(R.id.todo_time, whenText)
                row.setTextColor(R.id.todo_time, muted)
                row.setInt(R.id.todo_check, "setColorFilter", item.optInt("color", accent))
                row.setContentDescription(R.id.todo_check, "完成 $titleText")
                row.setOnClickPendingIntent(R.id.todo_check, action(COMPLETE, item))
                row.setOnClickPendingIntent(R.id.todo_open, action(OPEN, item))
                card.addView(R.id.todo_rows, row)
            }
            // Keep short lists aligned with the first page instead of
            // stretching the last item over the entire remaining area.
            if (visible.isNotEmpty()) repeat(count - visible.size) {
                val spacer = RemoteViews(app.packageName, R.layout.todo_row)
                spacer.setViewVisibility(R.id.todo_open, View.INVISIBLE)
                spacer.setViewVisibility(R.id.todo_check, View.INVISIBLE)
                card.addView(R.id.todo_rows, spacer)
            }
            return card
        }
    }
}

package io.github.qianyuan1437.dayloom

import android.app.Activity
import android.app.KeyguardManager
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextClock
import android.widget.TextView

/** A dedicated, non-exported lock-screen task. Never unlock or start Flutter here. */
class AlarmActivity : Activity() {
    private val main = Handler(Looper.getMainLooper())
    private val guard by lazy { getSystemService(KeyguardManager::class.java)!! }
    private var rendered: Reminder? = null
    private var privateMode = false
    private val refresh = object : Runnable {
        override fun run() {
            // The timer, a notification action or a remote edit may dismiss us.
            val alarm = Reminders.active(this@AlarmActivity, intent)
            if (alarm == null) {
                finishAndRemoveTask()
                return
            }
            val hide = !alarm.test && guard.isDeviceSecure && guard.isKeyguardLocked
            if (rendered != alarm || hide != privateMode) {
                rendered = alarm
                privateMode = hide
                render(alarm, hide)
            }
            main.postDelayed(this, 1000)
        }
    }

    @Suppress("DEPRECATION")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun onStart() {
        super.onStart()
        refresh.run()
    }

    override fun onStop() {
        main.removeCallbacks(refresh)
        super.onStop()
    }

    override fun onNewIntent(next: Intent) {
        super.onNewIntent(next)
        setIntent(next)
        main.removeCallbacks(refresh)
        refresh.run()
    }

    private fun answer(later: Boolean) {
        val delivery = intent
        val app = applicationContext
        Reminders.worker.execute {
            Reminders.respond(app, delivery, later)
            runOnUiThread { if (intent === delivery) finishAndRemoveTask() }
        }
    }

    private fun dp(n: Int) = (n * resources.displayMetrics.density).toInt()
    private fun rounded(color: Int, radius: Int) = GradientDrawable().apply {
        setColor(color)
        cornerRadius = dp(radius).toFloat()
    }

    private fun render(item: Reminder, hide: Boolean) {
        val mint = Color.rgb(141, 233, 203)
        val muted = Color.rgb(181, 211, 205)
        val deep = Color.rgb(10, 52, 48)
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(28), dp(44), dp(28), dp(44))
        }
        fun place(view: View, top: Int, width: Int = -1, height: Int = -2, weight: Float = 0f) {
            content.addView(view, LinearLayout.LayoutParams(width, height, weight).apply {
                topMargin = dp(top)
            })
        }
        fun label(value: String, size: Float, color: Int, top: Int, lines: Int = 1) {
            place(TextView(this).apply {
                text = value
                textSize = size
                setTextColor(color)
                maxLines = lines
                ellipsize = TextUtils.TruncateAt.END
                gravity = Gravity.CENTER
            }, top)
        }
        fun button(title: String, later: Boolean) {
            place(Button(this).apply {
                text = title
                textSize = 17f
                setTextColor(if (later) deep else Color.WHITE)
                typeface = Typeface.DEFAULT_BOLD
                background = RippleDrawable(android.content.res.ColorStateList.valueOf(0x30000000),
                    rounded(if (later) mint else 0x22ffffff, 30), null)
                minimumHeight = dp(60)
                setOnClickListener { answer(later) }
            }, 14)
        }

        label(if (item.test) "Dayloom   ·   铃声测试" else "Dayloom   ·   日程闹钟", 15f, muted, 12)
        place(View(this), 24, height = 0, weight = 1f)
        place(ImageView(this).apply {
            setImageResource(R.drawable.ic_reminder)
            setColorFilter(mint)
            background = rounded(0x247cddbc, 44)
            setPadding(dp(21), dp(21), dp(21), dp(21))
        }, 0, dp(82), dp(82))
        place(TextClock(this).apply {
            format12Hour = "HH:mm"
            format24Hour = "HH:mm"
            textSize = 68f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            typeface = Typeface.create("sans-serif-light", Typeface.NORMAL)
        }, 20)
        label(if (hide) "日程时间到了" else item.title, 25f, Color.WHITE, 12, 3)
        label(if (hide) "解锁后查看日程详情" else item.body, 15f, muted, 10, 2)
        place(View(this), 30, height = 0, weight = 1.35f)
        button("稍后提醒  ·  ${item.snooze} 分钟", true)
        button("停止响铃", false)
        setContentView(ScrollView(this).apply {
            isFillViewport = true
            background = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(0xff17463f.toInt(), 0xff102c2c.toInt(), 0xff091a20.toInt()))
            addView(content)
        })
    }
}

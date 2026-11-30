package com.jisuzhang.ledger

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/**
 * 一屏底部的轻量确认框：金额 + 方向 + 推测的账户分类 + 三颗按钮。
 *
 * 【为什么用 WindowManager 而不是 Dialog】Dialog 需要 Activity 上下文，
 * 而本服务的宿主可能是任意前台 App。用 TYPE_APPLICATION_OVERLAY 才能
 * 浮在别人的页面之上（需要 SYSTEM_ALERT_WINDOW，由设置页引导授权）。
 *
 * 【为什么不用布局 XML】这一个框只有五个 TextView / 三颗按钮，
 * 用 Kotlin 拼比维护一份 layout + selector + 两套主题的 drawable 便宜。
 * 而且它必须跟随 Dart 传下来的配色走，XML 反而更难对齐 App 内主题。
 *
 * 【生命周期铁律】add 与 remove 必须成对，且只能发生在主线程；
 * 每次 show 前先 remove 旧的 —— 一次支付连续上报三条时，
 * 不留这一步会在 WindowManager 上堆三个框，用户点掉一个还剩两个。
 */
class FloatingConfirmWindow(private val context: Context) {

    /** show() 的结论：到底弹出来了没有，没弹出来是因为什么。 */
    data class ShowResult(val shown: Boolean, val reason: String?)

    private val windowManager =
        context.getSystemService(Context.WINDOW_SERVICE) as? WindowManager

    private var root: View? = null
    private var params: WindowManager.LayoutParams? = null
    private var token: String? = null
    private val handler = Handler(Looper.getMainLooper())
    private val dismissRunnable = Runnable { onAutoDismiss() }

    /** 是否正在显示。Dart 侧要用它决定"该不该再弹一次"。 */
    @Volatile
    var isShowing: Boolean = false
        private set

    /** 自动收起时长：够看清金额，不够看完账单详情。 */
    private val autoHideMs = 12_000L

    /**
     * 弹一个框，并如实返回结果。
     *
     * 【为什么不再先查 canDrawOverlays】上一版加了一道前置判定：没权限就直接
     * 回 no_overlay_permission，压根不试。这在 MIUI / ColorOS 这类 ROM 上会
     * 直接踩空 —— 它们的 Settings.canDrawOverlays 在服务上下文里偶尔返回
     * false，而 addView 其实能成功。结果就是「权限明明给了，却永远不弹，
     * 理由还写着没有权限」。判定只用来给错误加一句说明，不能替用户否决这次尝试。
     *
     * 【为什么不再带 FLAG_LAYOUT_NO_LIMITS】那个标志允许窗口画到屏幕之外，
     * 部分 ROM 会因此把 gravity=BOTTOM 的窗口整个推到可视区之外 ——
     * addView 不报错，界面上什么都没有。这是"看不见的窗口"最常见的来源。
     */
    @SuppressLint("ClickableViewAccessibility")
    fun show(
        amountText: String,
        isExpense: Boolean,
        categoryName: String?,
        accountName: String?,
        note: String?,
        draftToken: String?,
        onAction: (String, String?) -> Unit,
    ): ShowResult {
        if (windowManager == null) return ShowResult(false, "no_window_service")
        if (Looper.myLooper() != Looper.getMainLooper()) {
            // 通道回调本来就在主线程；走到这里说明调用方变了，宁可不弹也不猜。
            return ShowResult(false, "not_main_thread")
        }

        hideNow()
        val ctx = context
        val density = ctx.resources.displayMetrics.density
        fun dp(v: Int): Int = (v * density + 0.5f).toInt()

        val card = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(14), dp(11), dp(14), dp(9))
            background = GradientDrawable().apply {
                cornerRadius = dp(18).toFloat()
                setColor(0xF21C1F24.toInt())
                setStroke(dp(1), 0x33FFFFFF)
            }
        }

        val headRow = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val badge = TextView(ctx).apply {
            text = if (isExpense) "支出" else "收入"
            setTextColor(if (isExpense) 0xFFFFB74D.toInt() else 0xFF6FE39A.toInt())
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            setPadding(dp(7), dp(1), dp(7), dp(1))
            background = GradientDrawable().apply {
                cornerRadius = dp(999).toFloat()
                setColor(if (isExpense) 0x2EFFB74D else 0x2E6FE39A)
            }
        }
        val amount = TextView(ctx).apply {
            text = amountText
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 22f)
            setPadding(dp(8), 0, 0, 0)
        }
        headRow.addView(badge)
        headRow.addView(amount)

        val sub = TextView(ctx).apply {
            val parts = mutableListOf<String>()
            if (!categoryName.isNullOrBlank()) parts.add(categoryName)
            if (!accountName.isNullOrBlank()) parts.add(accountName)
            if (!note.isNullOrBlank()) parts.add(note)
            text = if (parts.isEmpty()) "未识别分类与账户，可点「改详情」" else parts.joinToString(" · ")
            setTextColor(0xB3FFFFFF.toInt())
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            setPadding(0, dp(5), 0, 0)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }

        val btnRow = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.END
            setPadding(0, dp(6), 0, 0)
        }
        fun button(label: String, key: String, primary: Boolean): Button =
            Button(ctx).apply {
                text = label
                isAllCaps = false
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                minWidth = 0
                minimumWidth = 0
                setPadding(dp(11), dp(4), dp(11), dp(4))
                setTextColor(if (primary) 0xFF101317.toInt() else 0xE6FFFFFF.toInt())
                background = GradientDrawable().apply {
                    cornerRadius = dp(999).toFloat()
                    setColor(if (primary) 0xFFFFB74D.toInt() else 0x22FFFFFF)
                }
                setOnClickListener {
                    // 先推按钮语义，再从窗口上摘下来。
                    // 这里**不能**走 hide()：那个方法会补一条 "timeout"，
                    // 于是 Dart 会先收到「记一笔」再收到「超时」，最后按超时收尾。
                    //
                    // 【token 必须一起带出去】十二秒里可能又来了一笔，
                    // Dart 侧 pendingCapture 已经换成新的那张。只回 action，
                    // 「记一笔」会把没看过的第二笔记上、timeout 会把第二笔搁置。
                    onAction(key, token)
                    runOnMain { hideNow() }
                }
            }
        btnRow.addView(button("忽略", "ignore", false))
        btnRow.addView(space(dp(6)))
        btnRow.addView(button("改详情", "edit", false))
        btnRow.addView(space(dp(6)))
        btnRow.addView(button("记一笔", "confirm", true))

        card.addView(headRow)
        card.addView(sub)
        card.addView(btnRow)

        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            android.graphics.PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.BOTTOM
            horizontalMargin = 0f
            y = dp(84)
        }

        val wrapper = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(24), 0, dp(24), 0)
            addView(card)
        }

        try {
            windowManager.addView(wrapper, lp)
        } catch (t: Throwable) {
            // 权限刚被撤销、系统冻结了窗口、ROM 特例：都在这儿。
            // 把 canDrawOverlays 的结果附在理由后面 —— 它能帮忙定位是权限
            // 还是别的原因，但不再用来提前否决这次尝试。
            val perm = if (PermissionStatusHelper.canDrawOverlay(context)) {
                "perm_ok"
            } else {
                "no_overlay_permission"
            }
            return ShowResult(false, perm + "|" + t.javaClass.simpleName + ":" + (t.message ?: ""))
        }
        root = wrapper
        params = lp
        token = draftToken
        isShowing = true
        handler.removeCallbacks(dismissRunnable)
        handler.postDelayed(dismissRunnable, autoHideMs)
        // addView 不抛异常不等于真的画出来了：部分 ROM 会把窗口加到一个
        // 不可见的层，或者在下一帧把它摘掉。半秒后回看一眼，画不出来就记账。
        verifyAttached(wrapper, amountText)
        return ShowResult(true, null)
    }

    /**
     * 落地自检：半秒后窗口还挂在窗口树上、且尺寸不为零，才算真的弹出来了。
     *
     * 【为什么值得多跑这一下】"addView 成功但看不见"是这类悬浮窗最阴的形态：
     * 日志干净、返回值正常、用户什么都没看到。把它变成一条诊断记录，
     * 下一次用户截图就能对得上。
     */
    private fun verifyAttached(wrapper: View, amountText: String) {
        handler.postDelayed({
            if (root !== wrapper) return@postDelayed
            val attached = wrapper.isAttachedToWindow
            val visibleSize = wrapper.width > 0 && wrapper.height > 0
            if (!attached || !visibleSize) {
                AutoCapturePrefs.noteOverlay(
                    context,
                    cents = 0L,
                    ok = false,
                    reason = "attached=" + attached + ",size=" + wrapper.width + "x" + wrapper.height +
                        ",text=" + amountText,
                )
                hideNow()
            }
        }, 500L)
    }

    /**
     * 外部关闭（Dart 下发 hideOverlay）。用户已经通过别的路径处理完了，不再补推送。
     *
     * 【为什么要带 token】十二秒的悬停期里常常已经来了第二笔，窗口上挂的是
     * 新的那张卡；而上一笔的超时回调还会走一遍 defer → hideOverlay。
     * 不带 token 地关，关掉的是用户正在看的那一张 —— 表现就是"卡闪了一下就没了"。
     * token 对不上就不动：那一笔的状态已经结算完，窗口不属于它。
     */
    fun hide(token: String? = null) {
        runOnMain {
            if (token != null && token != this.token) return@runOnMain
            hideNow()
        }
    }

    /** 自动收起到点：这条草稿没人处理，告诉 Dart 一句。 */
    private fun onAutoDismiss() {
        val t = token
        hideNow()
        if (t.isNullOrBlank()) {
            AutoCaptureBridge.pushOverlayAction(context.applicationContext, "timeout")
        } else {
            AutoCaptureBridge.pushOverlayAction(context.applicationContext, "timeout", t)
        }
    }

    /** 只销毁 View，不通知 Dart。用于"刚 show 又 show"的内部复位。 */
    private fun hideNow() {
        handler.removeCallbacks(dismissRunnable)
        val view = root ?: return
        root = null
        params = null
        token = null
        isShowing = false
        try {
            windowManager?.removeViewImmediate(view)
        } catch (t: Throwable) {
            // 已经不在窗口上（用户切换了 App、系统回收了窗口）。
        }
    }

    /** 进程退出 / 服务销毁时必须调，否则窗口会挂到下一次开机。 */
    fun destroy() {
        hideNow()
    }

    private fun space(px: Int): View = View(context).apply {
        layoutParams = LinearLayout.LayoutParams(px, 1)
    }

    private fun runOnMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) block() else handler.post(block)
    }
}

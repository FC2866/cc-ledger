package com.jisuzhang.ledger

import android.content.Context
import java.math.BigDecimal
import java.math.RoundingMode
import java.util.regex.Pattern

/**
 * Flutter engine 不在时，由原生自己顶一张悬浮框。
 *
 * 【为什么必须有这一层】这条链的解析在 Dart，弹窗也在 Dart —— 于是最典型的
 * 场景（用户杀掉界面、在微信里付款）根本没有 Dart 在跑。候选被塞进偏好等下次
 * 启动来取，付款页上一片安静。用户回来看到记录，只觉得"又不弹了"。
 *
 * 【为什么只取金额、不做分类】分类要读账户与分类表，那是 Dart 的活。这里只做
 * 一件最小的事：把这一笔的金额摆出来，让用户当场知道"我这儿接住了"。
 * 卡片头写「待核对」，用户点「记一笔」时先落一条意图，等 Dart 起来按同一条
 * 候选补完分类再入库 —— 账目口径仍然只有一份实现。
 */
object NativeQuickOverlay {

    private var window: FloatingConfirmWindow? = null

    /** 强锚点：这些词后面那个数才是这一笔。 */
    private val ANCHORS = listOf(
        "实付款", "实付", "支付成功", "付款成功", "交易成功", "已扣款", "已付款", "支付金额",
    )

    /** 汇总词：它们旁边的数不是这一笔（本月合计、待还、可用……）。 */
    private val SUMMARY = listOf(
        "本月", "上月", "累计", "合计", "总计", "可用", "待还", "余额", "总资产", "剩余",
    )

    private val NUMBER = Pattern.compile("-?\\d{1,7}(\\.\\d{1,2})?")

    /** 带货币符号的金额。「¥10.88」这类才是这一笔。 */
    private val SYMBOL = Pattern.compile("[¥￥$]\\s*(\\d{1,7}(\\.\\d{1,2})?)")

    /** 时长表述：「7天19小时后」「23时59分33秒」。这里面的数字不是钱。 */
    private val DURATION = Pattern.compile("\\d+\\s*[天日时小分秒]")

    /**
     * 在其他人页面上弹一张最小卡片。返回是否真的弹出来了。
     *
     * 【为什么复用 FloatingConfirmWindow】它已经处理了 TYPE_APPLICATION_OVERLAY、
     * 权限拒绝、主线程、addView 异常与 12 秒自动收起。另写一个只会多一份会跑偏的窗口代码。
     */
    fun show(context: Context, text: String, token: String?): FloatingConfirmWindow.ShowResult {
        if (!AutoCapturePrefs.isEnabled(context)) {
            return FloatingConfirmWindow.ShowResult(false, "disabled")
        }
        val cents = extractCents(text)
        if (cents <= 0L) {
            return FloatingConfirmWindow.ShowResult(false, "no_amount_in_text")
        }
        val w = window ?: FloatingConfirmWindow(context.applicationContext).also { window = it }
        val outcome = w.show(
            amountText = formatCents(cents),
            isExpense = true,
            categoryName = "待核对",
            accountName = null,
            note = null,
            draftToken = token,
        ) { action, draftToken ->
            // engine 不在：动作只能落盘，等 Dart 起来补处理。
            AutoCaptureBridge.pushOverlayAction(context.applicationContext, action, draftToken)
        }
        AutoCapturePrefs.noteOverlay(context, cents, outcome.shown, outcome.reason)
        return outcome
    }

    /**
     * 从一屏文字里取金额。
     *
     * 【为什么这么保守】取错了比不取更糟：用户会根据卡片上的数字决定记不记。
     * 所以只认「锚点后面紧跟的那个数」，并且跳过带汇总词的。看不到就返回 0，
     * 由 Dart 侧下次启动时再解析 —— 那条路径的规则完整。
     */
    fun extractCents(text: String): Long {
        if (text.isBlank()) return 0L
        var anchorAt = -1
        for (a in ANCHORS) {
            val i = text.indexOf(a)
            if (i >= 0 && (anchorAt < 0 || i < anchorAt)) anchorAt = i
        }
        val from = if (anchorAt >= 0) anchorAt else 0
        val window = text.substring(from, minOf(text.length, from + 40))

        // 【先只认带符号的】先用后付订单页长这样：
        // 「实付:¥0 / 售中，暂时不会确认收货并自动付款 / ¥10.88」。
        // 「实付」后面的第一个数是 0（占位符），再往后是「7天19小时后」
        // 这种时长 —— 按裸数字扫会把 7 当成 ¥7。带符号的那一个才是真金额。
        val sym = SYMBOL.matcher(window)
        while (sym.find()) {
            val cents = toCentsOrZero(sym.group(1))
            if (cents > 0L) return cents
        }

        val matcher = NUMBER.matcher(window)
        while (matcher.find()) {
            val raw = matcher.group()
            val start = matcher.start()
            val head = window.substring(maxOf(0, start - 6), start)
            if (SUMMARY.any { head.contains(it) }) continue
            // 时长表述里的数字不算金额。
            if (DURATION.matcher(head + raw).find()) continue
            val cents = toCentsOrZero(raw)
            if (cents > 0L) return cents
        }
        return 0L
    }

    private fun toCentsOrZero(raw: String): Long {
        val value = raw.toDoubleOrNull() ?: return 0L
        if (value <= 0.0 || value >= 1000000.0) return 0L
        return BigDecimal.valueOf(value).setScale(2, RoundingMode.HALF_UP)
            .multiply(BigDecimal(100)).toLong()
    }

    private fun formatCents(cents: Long): String {
        val v = BigDecimal.valueOf(cents, 2).setScale(2, RoundingMode.UNNECESSARY)
        return "¥" + v.toPlainString()
    }
}

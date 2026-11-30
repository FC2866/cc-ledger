package com.jisuzhang.ledger

import android.view.accessibility.AccessibilityNodeInfo

/**
 * 从一屏无障碍节点里抽出「一笔支付结果」的那几行文字。
 *
 * 【V37 重写原因——真机乱记的总根】旧版把整棵树压成一段 240 字交给 Dart，
 * 判据只有「这段里有没有钱」。于是 App 首页的本月支出合计、流水页汇总、
 * 支付宝花呗还款选择页的待还金额、余额宝的可用余额，全都被当成一笔支付
 * 弹了框。买了教训之后这里改成两层门禁：
 *   1. 先按行收集，再找出「成交锚点行」（支付成功 / 交易成功 / 已付款 …）。
 *      一屏里连一个成交锚点都没有，就说明这不是成交结果页 —— 直接返回 null，
 *      一个字都不上报。浏览页、列表页、资产页、还款选择页全部在这一步被挡掉。
 *   2. 只取锚点行上下各 WINDOW_RADIUS 行。锚点旁边才是这一笔的钱，
 *      远处的原价、优惠券、福利金额、广告位金额根本进不了这段文本。
 *
 * 【为什么不在这里判金额、分类、账户】词表和偏好全在 Dart 侧，
 * 改一句同义词要重新编译安装 APK 是荒唐的。原生只负责「哪几行算这一笔」。
 *
 * 【为什么要节流】支付 App 的页面在动画、倒计时、金额跳动时会连续刷新，
 * 一次支付能触发十几帧 WINDOW_CONTENT_CHANGED。不节流等于一次支付弹十次框。
 */
class CandidateTextExtractor(
    private val sameTextCooldownMs: Long = 5000L,
    private val minIntervalMs: Long = 900L,
    private val maxChars: Int = 240,
    private val maxNodes: Int = 400,
) {
    private var lastText: String? = null
    private var lastTextAtMs: Long = 0L
    private var lastEmitAtMs: Long = 0L

    fun reset() {
        lastText = null
        lastTextAtMs = 0L
        lastEmitAtMs = 0L
    }

    /** 抽出「这一笔」的那几行。没有成交锚点、或窗口里没有钱，都返回 null。 */
    fun extract(root: AccessibilityNodeInfo?): String? {
        if (root == null) return null
        val lines = ArrayList<String>(64)
        val budget = intArrayOf(maxNodes)
        try {
            walk(root, lines, 0, budget)
        } catch (t: Throwable) {
            // 有的 ROM 在节点已经被回收后给 NullPointerException。
            return null
        }
        if (lines.isEmpty()) return null

        val anchor = firstAnchorIndex(lines)
        if (anchor < 0) return null

        val from = if (anchor - WINDOW_RADIUS < 0) 0 else anchor - WINDOW_RADIUS
        val toRaw = anchor + WINDOW_RADIUS + 1
        val to = if (toRaw > lines.size) lines.size else toRaw
        val out = StringBuilder()
        for (i in from until to) {
            val line = lines[i].trim()
            if (line.isEmpty()) continue
            if (out.isNotEmpty()) out.append(0x0A.toChar())
            out.append(line)
            if (out.length >= maxChars) break
        }
        var text = out.toString().trim()
        if (text.isEmpty()) return null
        if (text.length > maxChars) text = text.substring(0, maxChars)
        if (!containsMoney(text)) return null
        return text
    }

    /** 这段文字此刻该不该上报。 */
    fun shouldEmit(text: String, nowMs: Long): Boolean {
        if (nowMs - lastEmitAtMs < minIntervalMs) return false
        if (text == lastText && nowMs - lastTextAtMs < sameTextCooldownMs) return false
        lastText = text
        lastTextAtMs = nowMs
        lastEmitAtMs = nowMs
        return true
    }

    /** 第一个带成交锚点的行。找不到返回 -1。 */
    private fun firstAnchorIndex(lines: List<String>): Int {
        for (i in lines.indices) {
            val line = lines[i]
            // 【V52 为什么不再整行跳过长行】原来这里有一句
            // `if (line.length > 40) continue`，本意是躲开「本月支出 1,234」
            // 那种汇总行。可它同时躲掉了另一种更常见的东西：微信、支付宝
            // 把整屏内容塞进一个 contentDescription（「支付成功 ¥0.01 某某某
            // 完成」整段一个节点），这类行动辄七八十个字 —— 锚点就在里面，
            // 整行却被跳过，于是「付款成功页什么都不发生」。
            // 现在改成：长行不跳过，只要锚点不在汇总语境里就认。
            if (line.isEmpty()) continue
            if (!containsAnchor(line)) continue
            // 「本月支出」「可用余额」这类句子含方向词但不是成交，跳过去。
            if (containsSummaryWord(line)) continue
            return i
        }
        return -1
    }

    private fun walk(
        node: AccessibilityNodeInfo?,
        lines: ArrayList<String>,
        depth: Int,
        budget: IntArray,
    ) {
        if (node == null || depth > DEPTH_LIMIT || budget[0] <= 0) return
        budget[0] -= 1
        appendLine(node.text, lines)
        appendLine(node.contentDescription, lines)
        val count = node.childCount
        for (i in 0 until count) {
            if (budget[0] <= 0) return
            walk(node.getChild(i), lines, depth + 1, budget)
        }
    }

    /** 一个节点一段。整段重复（text 与 contentDescription 一样）只留一份。 */
    private fun appendLine(value: CharSequence?, lines: ArrayList<String>) {
        if (value.isNullOrBlank()) return
        val s = value.toString().replace(Regex("[ \\t]+"), " ").trim()
        if (s.isEmpty()) return
        val last = if (lines.isEmpty()) null else lines[lines.size - 1]
        if (last == s) return
        lines.add(s)
    }

    companion object {
        private const val DEPTH_LIMIT = 20

        /** 锚点行上下各取几行。微信弹层是「支付成功 / 商户 / ￥5.50」三行紧挨，
         *  淘宝账单详情是「-38.16 / 交易成功 / 支付时间…」，四行足够，留一行余量。 */
        private const val WINDOW_RADIUS = 5

        /** 成交锚点。这张表只用来定窗口中心，判账仍由 Dart 侧负责，所以宁可少不可滥。 */
        private val ANCHORS = listOf(
            "支付成功", "付款成功", "交易成功", "已付款", "已支付", "已扣款",
            "扣款成功", "已收款", "收款成功", "转账成功", "实付款", "实付",
            "付款金额", "支付金额", "成交价", "到账", "已到账",
            "退款成功", "已退款", "还款成功", "已还款",
            // 【先用后付的订单页】这一页没有「支付成功」—— 钱要等确认收货才扣，
            // 页面上只有「先用后付 实付:¥0」。不把这三个词算成锚点，
            // 整页会在第一层门禁就被挡掉，货收到了也记不上账。
            "先用后付", "先享后付", "0元下单",
        )

        /** 汇总/资产句里的方向词不算成交 —— 这些词出现说明这一行在报账。 */
        private val SUMMARY_WORDS = listOf(
            "本月", "上月", "本周", "上周", "本年", "去年", "今日", "昨日",
            "累计", "总计", "合计", "平均", "剩余", "余额", "可用", "额度",
            "预算", "总资产", "资产", "收益", "利息", "待还", "应还", "冻结",
        )

        /** 带货币符号的金额：「￥28.5」「¥ 30」。 */
        private val SYMBOL = Regex("[¥￥$]\\s*[0-9]")

        /** 「28.50 元」。 */
        private val YUAN = Regex("[0-9]{1,7}(\\.[0-9]{1,2})?\\s*元")

        /** 独立的两位小数：「28.50」，排除时间与百分比。负号允许（账单详情 -38.16）。 */
        private val DECIMAL = Regex("(?<![0-9:.])-?[0-9]{1,7}\\.[0-9]{2}(?![0-9:％%])")

        fun containsMoney(text: String): Boolean =
            SYMBOL.containsMatchIn(text) || YUAN.containsMatchIn(text) || DECIMAL.containsMatchIn(text)

        private fun containsAnchor(line: String): Boolean {
            for (a in ANCHORS) if (line.contains(a)) return true
            return false
        }

        private fun containsSummaryWord(line: String): Boolean {
            for (w in SUMMARY_WORDS) if (line.contains(w)) return true
            return false
        }
    }
}

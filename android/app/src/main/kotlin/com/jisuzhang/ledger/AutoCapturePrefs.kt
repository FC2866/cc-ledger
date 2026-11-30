package com.jisuzhang.ledger

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * 原生侧的存储位：总开关、积压候选队列、最近一次「采到什么 / 弹没弹出来」。
 *
 * 【为什么原生也要存一份总开关】无障碍服务跑在没有 Flutter 的进程上下文里，
 * 它每次窗口刷新都要决定"要不要采"。这个判断不能等 Dart 回答（通道是异步的，
 * 等回来页面早换了）。所以 Dart 拨开关时顺手把值写到这边，原生同步读。
 *
 * 【为什么积压是队列不是单键】一次支付常连着上报好几次（金额出现、按钮变灰、
 * 结果页刷新）。原来只留最后一个字符串，前几条被无声覆盖 —— 用户事后只知道
 * "这笔没记上"，一条线索都没有。队列保留最近几条，取的时候按顺序补。
 */
object AutoCapturePrefs {
    private const val FILE = "auto_capture"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_PENDING_QUEUE = "pending_queue"
    private const val KEY_PENDING_LEGACY = "pending"
    private const val KEY_OVERLAY_QUEUE = "overlay_queue"
    private const val KEY_LAST_SEND = "last_send"
    private const val KEY_LAST_OVERLAY = "last_overlay"
    private const val KEY_LAST_SHOW = "last_show"
    private const val KEY_OVERLAY_ATTEMPTS = "overlay_attempts"
    /** 「只记微信 / 支付宝的付款」：为真时只放行微信支付宝，为假时一屏都不采。 */
    private const val KEY_PAY_ONLY = "pay_only"

    /**
     * 只记付款时唯一放行的两个包名。
     *
     * 【为什么是常量不是偏好】它是产品定义，不是用户设置。用户能选的只有
     * 「要不要只记付款」这一颗开关；放行名单一旦可改，就会出现「只记微信」
     * 却没放行微信这种自相矛盾的状态。Dart 侧 kPayOnlyPackages 是同一份名单，
     * 两处必须一起改。
     */
    private val PAY_ONLY_PACKAGES = listOf("com.tencent.mm", "com.eg.android.AlipayGphone")

    /** 诊断里保留最近几次下发：一次付款会连报几条，只看最后一次容易误判。 */
    private const val MAX_ATTEMPTS = 5

    /** 队列上限：积压再多也只是等人来确认，存太多会让一次启动弹出一长串。 */
    private const val MAX_PENDING = 8

    /** 诊断里保留的原文长度：够看出来是哪一笔，又不至于把整屏塞进偏好。 */
    private const val TEXT_SNIPPET = 240

    fun isEnabled(context: Context): Boolean = prefs(context).getBoolean(KEY_ENABLED, false)

    fun setEnabled(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_ENABLED, enabled).apply()
    }

    /**
     * 源头白名单开着没有。默认 true。
     *
     * 【为什么默认 true，这和 V46 的默认 false 正好相反】V46 那颗是用户开关，
     * 默认关 = 一个事件都不采，符合「没点头就别看屏幕」。V51 起它不再由用户
     * 拨了：设置页只剩总开关一颗，白名单变成产品定义。默认 false 会变成
     * 一个致命陷阱 —— 用户只拨了总开关、从没进过二级页，原生侧这个键不存在，
     * 于是 isPayOnly 读到 false，无障碍服务在 :54 直接 return，一个事件都不采。
     * 界面显示「已开启」，付款页却什么都不发生，这就是 V51 用户报障
     * 「权限都开了却不自动记账」的真因。
     *
     * 现在两道闸合并成一道：总开关关掉 = 不采；总开关开着 = 只采微信与支付宝
     * 的付款。白名单从「用户选项」退化成「常量」，默认值必须站在常量这一边。
     */
    fun isPayOnly(context: Context): Boolean = prefs(context).getBoolean(KEY_PAY_ONLY, true)

    fun setPayOnly(context: Context, payOnly: Boolean) {
        prefs(context).edit().putBoolean(KEY_PAY_ONLY, payOnly).apply()
    }

    /**
     * 这个包名在只记付款的放行名单里没有。
     *
     * 【为什么要认 "包名:进程名"】微信的推送、支付宝的辅助进程都长成
     * com.tencent.mm:push 这种样子，前缀相同却是另一个进程。窗口事件里的
     * packageName 有时就是带后缀的那个，只比相等会漏。
     */
    fun isPayOnlyPackage(pkg: String): Boolean {
        if (pkg.isBlank()) return false
        for (p in PAY_ONLY_PACKAGES) {
            if (pkg == p || pkg.startsWith(p + ":")) return true
        }
        return false
    }

    /** 追加一条没送出去的候选。后一条不再覆盖前一条。 */
    fun storePending(context: Context, payload: String) {
        val queue = readQueue(context)
        queue.put(payload)
        while (queue.length() > MAX_PENDING) queue.remove(0)
        prefs(context).edit().putString(KEY_PENDING_QUEUE, queue.toString()).apply()
    }

    /** 取走全部积压（含旧版本留下的单条格式）。取完清空。 */
    fun takePendingAll(context: Context): List<String> {
        val p = prefs(context)
        val out = ArrayList<String>()
        val legacy = p.getString(KEY_PENDING_LEGACY, null)
        if (!legacy.isNullOrBlank()) out.add(legacy)
        val queue = readQueue(context)
        for (i in 0 until queue.length()) {
            val raw = queue.optString(i, "")
            if (raw.isNotBlank()) out.add(raw)
        }
        p.edit().remove(KEY_PENDING_LEGACY).remove(KEY_PENDING_QUEUE).apply()
        return out
    }

    fun pendingCount(context: Context): Int {
        val legacy =
            if (prefs(context).getString(KEY_PENDING_LEGACY, null).isNullOrBlank()) 0 else 1
        return legacy + readQueue(context).length()
    }

    /**
     * 存一条「用户按了悬浮框但当时没有 Dart 侧能接」的动作。
     *
     * 【为什么要存】engine 被回收（用户从最近任务划掉、进程被系统杀掉）时，
     * 悬浮框可能还挂在屏幕上 —— 它是挂在 applicationContext 上的。用户这时
     * 按「记一笔」，invokeMethod 无处可去，于是：界面上框消失了，那笔状态却没变。
     * 用户以为记上了，其实还躺在待确认里。存下来，下次启动按顺序补。
     */
    fun storeOverlayAction(context: Context, payload: String) {
        val queue = readArray(context, KEY_OVERLAY_QUEUE)
        queue.put(payload)
        while (queue.length() > MAX_PENDING) queue.remove(0)
        prefs(context).edit().putString(KEY_OVERLAY_QUEUE, queue.toString()).apply()
    }

    fun takeOverlayActions(context: Context): List<String> {
        val p = prefs(context)
        val queue = readArray(context, KEY_OVERLAY_QUEUE)
        val out = ArrayList<String>()
        for (i in 0 until queue.length()) {
            val raw = queue.optString(i, "")
            if (raw.isNotBlank()) out.add(raw)
        }
        p.edit().remove(KEY_OVERLAY_QUEUE).apply()
        return out
    }

    /** 记一条「服务真的采到并推上来了」。设置页靠它回答「到底有没有采到」。 */
    fun noteEmit(context: Context, text: String, atMs: Long) {
        val obj = JSONObject().apply {
            put("text", if (text.length > TEXT_SNIPPET) text.substring(0, TEXT_SNIPPET) else text)
            put("atMs", atMs)
        }
        prefs(context).edit().putString(KEY_LAST_SEND, obj.toString()).apply()
    }

    fun lastEmit(context: Context): JSONObject? = readObject(context, KEY_LAST_SEND)

    /** 记一次悬浮框下发结果。ok=false 时 reason 说明为什么没弹出来。 */
    fun noteOverlay(context: Context, cents: Long, ok: Boolean, reason: String?) {
        val obj = JSONObject().apply {
            put("cents", cents)
            put("ok", ok)
            put("reason", reason ?: "")
            put("atMs", System.currentTimeMillis())
        }
        appendAttempt(context, obj)
        val edit = prefs(context).edit().putString(KEY_LAST_OVERLAY, obj.toString())
        if (ok) edit.putLong(KEY_LAST_SHOW, System.currentTimeMillis())
        edit.apply()
    }

    /** 最近几次下发记录，新的在最后。 */
    fun overlayAttempts(context: Context): JSONArray = readArray(context, KEY_OVERLAY_ATTEMPTS)

    /**
     * 追加一条下发记录。
     *
     * 【为什么要留历史而不是只留最后一条】"弹了一下又没了""几次里只弹了一次"
     * 这类反馈，只看最后一次的数字永远对不上。留五条，用户截一张诊断页的图，
     * 就能看出到底是每次都没弹，还是弹了又被什么顶掉。
     */
    private fun appendAttempt(context: Context, entry: JSONObject) {
        val arr = readArray(context, KEY_OVERLAY_ATTEMPTS)
        arr.put(entry)
        while (arr.length() > MAX_ATTEMPTS) arr.remove(0)
        prefs(context).edit().putString(KEY_OVERLAY_ATTEMPTS, arr.toString()).apply()
    }

    fun lastOverlay(context: Context): JSONObject? = readObject(context, KEY_LAST_OVERLAY)

    fun lastShowAt(context: Context): Long = prefs(context).getLong(KEY_LAST_SHOW, 0L)

    private fun readObject(context: Context, key: String): JSONObject? = try {
        prefs(context).getString(key, null)?.let { JSONObject(it) }
    } catch (t: Throwable) {
        null
    }

    private fun readArray(context: Context, key: String): JSONArray {
        val raw = prefs(context).getString(key, null) ?: return JSONArray()
        return try {
            JSONArray(raw)
        } catch (t: Throwable) {
            JSONArray()
        }
    }

    private fun readQueue(context: Context): JSONArray {
        val raw = prefs(context).getString(KEY_PENDING_QUEUE, null) ?: return JSONArray()
        return try {
            JSONArray(raw)
        } catch (t: Throwable) {
            JSONArray()
        }
    }

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)
}

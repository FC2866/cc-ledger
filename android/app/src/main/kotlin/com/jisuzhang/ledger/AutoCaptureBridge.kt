package com.jisuzhang.ledger

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

/**
 * 原生 → Dart 的单向推送口。
 *
 * 【为什么是单例而不是每个类各建一个】无障碍服务、悬浮框、Activity
 * 三处都要往同一条通道说话。各建一个 MethodChannel 实例在 Flutter 侧会
 * 被最后一次 setMethodCallHandler 覆盖掉，表现是"只有悬浮框的按钮有效"。
 *
 * 【engine 不在时的策略】通道为 null 就把候选写进 SharedPreferences 队列，
 * 等 Flutter 起来主动来取（见 AutoCapturePrefs.takePendingAll）。
 * 这条路径比"丢消息"重要得多：用户关了界面去付款，正是自动记账要接的时刻。
 */
object AutoCaptureBridge {
    const val CHANNEL = "com.jisuzhang.ledger/auto_capture"
    const val METHOD_CANDIDATE = "onCandidate"
    const val METHOD_OVERLAY_ACTION = "onOverlayAction"

    private var channel: MethodChannel? = null

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, CHANNEL)
    }

    fun detach() {
        channel = null
    }

    fun pushCandidate(context: Context, text: String, packageName: String, atMs: Long) {
        val payload = JSONObject().apply {
            put("text", text)
            put("packageName", packageName)
            put("capturedAtMs", atMs)
        }
        // 先落一条「最近采到什么」，无论后面送达与否都可以查。
        AutoCapturePrefs.noteEmit(context, text, atMs)
        val ch = channel
        if (ch == null) {
            AutoCapturePrefs.storePending(context, payload.toString())
            // 【engine 不在也要让用户看到】这条路径正是「杀了界面去付款」，
            // 也就是自动记账最该说话的时刻。原生这张卡只报金额，分类留到
            // Dart 起来再补，但"我接住了"这句话必须当场说出口。
            NativeQuickOverlay.show(context, text, null)
            return
        }
        ch.invokeMethod(METHOD_CANDIDATE, payload.toMap())
    }

    /**
     * 悬浮框上按了哪颗按钮 / 自动收起。
     *
     * 【为什么带上 token】十二秒里可能又来了一笔，pendingCapture 已经换成新的
     * 那张。只传 action，Dart 只能拿"当前悬着的那一笔"去对，于是「记一笔」
     * 会把没看过的第二笔记上、timeout 会把第二笔搁置掉。token 就是那一笔的
     * poolKey，回传之后按它找回原草稿。
     */
    fun pushOverlayAction(context: Context?, action: String, token: String? = null) {
        val payload = JSONObject().apply {
            put("action", action)
            if (!token.isNullOrBlank()) put("token", token)
        }
        val ch = channel
        if (ch == null) {
            // engine 不在了：用户这一下按钮不能白按。落盘，下次启动补。
            if (context != null) AutoCapturePrefs.storeOverlayAction(context, payload.toString())
            return
        }
        ch.invokeMethod(METHOD_OVERLAY_ACTION, payload.toMap())
    }

    private fun JSONObject.toMap(): Map<String, Any?> = mapOf(
        "text" to optString("text"),
        "packageName" to optString("packageName"),
        "capturedAtMs" to optLong("capturedAtMs"),
        "action" to optString("action"),
        "token" to optString("token"),
    )
}

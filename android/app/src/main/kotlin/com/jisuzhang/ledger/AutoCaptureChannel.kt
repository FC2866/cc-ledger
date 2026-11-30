package com.jisuzhang.ledger

import android.app.Activity
import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.math.BigDecimal
import java.math.RoundingMode

/**
 * 自动记账的 Dart 侧入口：权限查询、跳设置页、下发悬浮框。
 *
 * 【为什么通道处理放在单独文件里】MainActivity 现在已经有一整段启动图闸门
 * 的逻辑和它自己的通道。再往里塞七个 case，那个类的主题就散了 ——
 * 而这条通道真正关心的是"权限"和"窗口"，跟启动流程毫无关系。
 *
 * 【为什么 showOverlay 用 applicationContext】悬浮框要活得比 Activity 久：
 * 用户确认完可能顺手切走了 App。用 Activity 上下文，窗口会跟着 Activity
 * 一起被回收，用户回来点「记一笔」时框已经没了。
 */
object AutoCaptureChannel {

    private var window: FloatingConfirmWindow? = null
    private var channel: MethodChannel? = null

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        val app = activity.applicationContext
        AutoCaptureBridge.attach(messenger)
        val ch = MethodChannel(messenger, AutoCaptureBridge.CHANNEL)
        ch.setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
            try {
                handle(app, call, result)
            } catch (t: Throwable) {
                result.error("auto_capture_failed", t.message ?: "unknown", null)
            }
        }
        channel = ch
    }

    fun detach() {
        window?.destroy()
        window = null
        channel?.setMethodCallHandler(null)
        channel = null
        AutoCaptureBridge.detach()
    }

    private fun handle(app: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "permissionState" -> result.success(PermissionStatusHelper.snapshot(app))
            "isServiceEnabled" -> result.success(PermissionStatusHelper.isAccessibilityEnabled(app))
            "isServiceConnected" -> result.success(PermissionStatusHelper.isServiceConnected())
            "openAccessibilitySettings" ->
                result.success(PermissionStatusHelper.openAccessibilitySettings(app))
            "openOverlaySettings" ->
                result.success(PermissionStatusHelper.openOverlaySettings(app))

            "setCaptureEnabled" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                AutoCapturePrefs.setEnabled(app, enabled)
                result.success(true)
            }

            // 「只记微信 / 支付宝的付款」。单个布尔，读写都走这里。
            "payOnly" -> result.success(AutoCapturePrefs.isPayOnly(app))
            "setPayOnly" -> {
                val value = call.argument<Boolean>("payOnly") ?: true
                AutoCapturePrefs.setPayOnly(app, value)
                result.success(true)
            }

            // 积压的那些：Flutter 起来时取一次，取完原生就清掉。
            // 【为什么改成整队取】一次支付会连着上报好几条，原来只留最后一个
            // 字符串，前几条被静默覆盖 —— 事后完全查不出丢在哪。
            "takePendingCandidates" -> {
                val raws = AutoCapturePrefs.takePendingAll(app)
                result.success(raws.mapNotNull { decodePending(it) })
            }
            // 老方法保留：万一有旧版 Dart 还在调，别让它砸在这儿。
            "takePendingCandidate" -> {
                val raws = AutoCapturePrefs.takePendingAll(app)
                result.success(raws.firstNotNullOfOrNull { decodePending(it) })
            }

            "showOverlay" -> {
                val cents = (call.argument<Number>("amountCents") ?: 0).toLong()
                if (cents <= 0L) {
                    result.success(mapOf("shown" to false, "reason" to "zero_amount"))
                    return
                }
                val isExpense = call.argument<Boolean>("isExpense") ?: true
                val w = window ?: FloatingConfirmWindow(app).also { window = it }
                val outcome = w.show(
                    amountText = formatCents(cents),
                    isExpense = isExpense,
                    categoryName = call.argument<String>("categoryName"),
                    accountName = call.argument<String>("accountName"),
                    note = call.argument<String>("note"),
                    draftToken = call.argument<String>("token"),
                ) { action, draftToken ->
                    // 用户按了哪颗按钮，直接推给 Dart。这里不转发给原生的
                    // 任何状态机 —— 决策只做一遍，做在 Dart 侧。
                    AutoCaptureBridge.pushOverlayAction(app, action, draftToken)
                }
                // 【不能再无条件 success(true)】没有悬浮窗权限时 addView 会抛，
                // 原来这里照样回 true，于是"弹不出来"在整条链路上静默消失。
                AutoCapturePrefs.noteOverlay(app, cents, outcome.shown, outcome.reason)
                result.success(
                    mapOf("shown" to outcome.shown, "reason" to outcome.reason),
                )
            }
            // 积压的按钮动作：engine 不在时按下的那些，启动时补处理。
            "takeOverlayActions" -> {
                result.success(
                    AutoCapturePrefs.takeOverlayActions(app).mapNotNull { decodeAction(app, it) },
                )
            }

            "hideOverlay" -> {
                // token 为空表示无条件关（用户在 App 里点了确认/忽略）。
                // 带 token 时只关属于它的那一张，避免关掉后来者的卡。
                window?.hide(call.argument<String>("token"))
                result.success(true)
            }
            "isOverlayShowing" -> result.success(window?.isShowing == true)

            // 设置页的「诊断」：现在到底有没有采到、弹没弹出来、卡在哪一环。
            "diagnostics" -> {
                val last = AutoCapturePrefs.lastEmit(app)
                val overlay = AutoCapturePrefs.lastOverlay(app)
                result.success(
                    mapOf(
                        "enabled" to AutoCapturePrefs.isEnabled(app),
                        "serviceEnabled" to PermissionStatusHelper.isAccessibilityEnabled(app),
                        "serviceConnected" to PermissionStatusHelper.isServiceConnected(),
                        "overlayGranted" to PermissionStatusHelper.canDrawOverlay(app),
                        "overlayShowing" to (window?.isShowing == true),
                        "pendingCount" to AutoCapturePrefs.pendingCount(app),
                        "lastEmitAtMs" to (last?.optLong("atMs") ?: 0L),
                        "lastEmitText" to (last?.optString("text") ?: ""),
                        "lastOverlayAtMs" to (overlay?.optLong("atMs") ?: 0L),
                        "lastOverlayOk" to (overlay?.optBoolean("ok") ?: false),
                        "lastOverlayReason" to (overlay?.optString("reason") ?: ""),
                        "lastShowAtMs" to AutoCapturePrefs.lastShowAt(app),
                        "attempts" to decodeAttempts(app),
                    ),
                )
            }

            else -> result.notImplemented()
        }
    }

    private fun decodeAction(app: Context, raw: String): Map<String, Any?>? = try {
        val obj = org.json.JSONObject(raw)
        mapOf(
            "action" to obj.optString("action"),
            "token" to obj.optString("token"),
        )
    } catch (t: Throwable) {
        null
    }

    /// 最近几次下发记录：新 → 旧。诊断页用它区分「一次都没弹」与「弹了又没了」。
    private fun decodeAttempts(app: Context): List<Map<String, Any?>> {
        val arr = AutoCapturePrefs.overlayAttempts(app)
        val out = ArrayList<Map<String, Any?>>(arr.length())
        for (i in arr.length() - 1 downTo 0) {
            val o = arr.optJSONObject(i) ?: continue
            out.add(
                mapOf(
                    "cents" to o.optLong("cents"),
                    "ok" to o.optBoolean("ok"),
                    "reason" to o.optString("reason"),
                    "atMs" to o.optLong("atMs"),
                ),
            )
        }
        return out
    }

    private fun decodePending(raw: String): Map<String, Any?>? = try {
        val obj = org.json.JSONObject(raw)
        mapOf(
            "text" to obj.optString("text"),
            "packageName" to obj.optString("packageName"),
            "capturedAtMs" to obj.optLong("capturedAtMs", System.currentTimeMillis()),
        )
    } catch (t: Throwable) {
        null
    }

    /** 到分：整数运算，不碰浮点。 */
    private fun formatCents(cents: Long): String {
        val v = BigDecimal.valueOf(cents, 2).setScale(2, RoundingMode.UNNECESSARY)
        return "¥" + v.toPlainString()
    }
}

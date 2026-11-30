package com.jisuzhang.ledger

import android.accessibilityservice.AccessibilityService
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

/**
 * 读屏服务：只在"有金额且有付款/收款字样"的窗口变化时上报一句文本。
 *
 * 【为什么是无障碍而不是 NotificationListener】
 * 通知监听要开额外的权限、且只在出通知时才有内容 —— 很多扫码付的成功页
 * 根本不出通知。无障碍能看到当前窗口的文本树，覆盖更全，代价是用户必须
 * 手动到系统设置里开启，所以设置页要把这条引导写清楚。
 *
 * 【为什么只上报文本、不在这里判断账目】
 * 解析、去重、默认账户/分类全在 Dart 侧（本地优先）。原生只做两件不依赖
 * Flutter 的事：采到文本、节流。这样解析逻辑只有一份，改规则不用重编 APK。
 *
 * 【省电】eventTypes 只订 WINDOW_STATE_CHANGED 与 WINDOW_CONTENT_CHANGED，
 * 且 minIntervalMs = 900ms 强制节流。支付宝付款页在做动画时一次能推十几个
 * content-changed，不节流会把电池和主线程都吃光。
 */
class PaymentAccessibilityService : AccessibilityService() {

    private val extractor = CandidateTextExtractor()

    override fun onServiceConnected() {
        super.onServiceConnected()
        connected = true
        extractor.reset()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val ev = event ?: return
        if (!AutoCapturePrefs.isEnabled(this)) return

        // 只关心有内容变化的窗口；聚焦/滚动这类事件里没有文本树。
        when (ev.eventType) {
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED,
            AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED,
            AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED -> Unit
            else -> return
        }

        val pkg = ev.packageName?.toString() ?: return
        if (pkg == packageName) return // 自己 App 的界面不算外部支付

        // 【只记付款：唯一一道源头闸，放在 extract 之前】V46 起这颗开关
        // 关掉等于「什么都不记」，所以判据是两段：开关关着，或者包名不在
        // 放行名单里，都在遍历文本树之前 return。淘宝京东拼多多的每一屏
        // 都在报价，采到再在上层丢掉等于白烧电。判据是包名，页面上写多少句
        //「支付成功」都不改变它来自哪个 App。
        if (!AutoCapturePrefs.isPayOnly(this)) return
        if (!AutoCapturePrefs.isPayOnlyPackage(pkg)) return

        // 【V52 为什么要遍历 windows】微信支付成功页在很多机型上不是
        // rootInActiveWindow：那个窗口是系统弹出的「完成」浮层，文本树只有
        // 一个按钮，锚点和金额都在它下面那层。只看 rootInActiveWindow 会
        // 一路 null 到底，用户看到的就是「权限都开了，付款成功什么都不发生」。
        // 先试活动窗口，采不到再顺着 windows 挨个试一遍 —— 每屏只多几十次
        // 节点读，和漏掉一笔账比起来不值一提。
        var text: String? = extractor.extract(rootInActiveWindow)
        if (text == null) {
            try {
                for (win in windows) {
                    val r = win.root ?: continue
                    val t = extractor.extract(r)
                    if (t != null) {
                        text = t
                        break
                    }
                }
            } catch (t: Throwable) {
                // 部分 ROM 在遍历 windows 时会抛，采不到就算了。
            }
        }
        val captured = text ?: return
        val now = SystemClock.elapsedRealtime()
        if (!extractor.shouldEmit(captured, now)) return

        AutoCaptureBridge.pushCandidate(this, captured, pkg, System.currentTimeMillis())
    }

    override fun onInterrupt() {
        // 系统要求实现，没有可中断的工作。
    }

    override fun onUnbind(intent: android.content.Intent?): Boolean {
        connected = false
        extractor.reset()
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        connected = false
        extractor.reset()
        super.onDestroy()
    }

    companion object {
        /** 服务是否真的在跑。权限开着但进程被系统杀掉时这里是 false。 */
        @Volatile
        var connected: Boolean = false
            private set
    }
}

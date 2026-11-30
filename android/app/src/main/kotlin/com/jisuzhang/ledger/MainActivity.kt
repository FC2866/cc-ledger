package com.jisuzhang.ledger

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 告诉 Dart 侧「用户终于能看见界面了」。
 *
 * 【为什么需要这个信号】冷启动时 Android 先铺一张启动图（splash / launch window），
 * Flutter 的首帧其实已经在它底下画完并 rasterize 了。首屏那些「从 0 滚到真值」的
 * 260ms、环图那 420ms 生长，全部发生在被遮住的区间，等启动图退场，用户第一眼
 * 就是终值 —— 动效等于不存在。
 *
 * 走过两条死路，记在这里免得再撞：
 * 1) Dart 侧 addPostFrameCallback + 固定延迟 600ms：首帧 rasterize 在 1.5-1.8s，
 *    启动图到 4s 才退，闸门开得太早。
 * 2) onWindowFocusChanged(true)：窗口在启动图还盖着的时候就已经拿到焦点了，
 *    实测 Flutter engine 初始化后 151ms 就回调，早了整整两秒多。
 *
 * 正解是系统自己给的那一下：Android 12（API 31）起 SplashScreen 有
 * setOnExitAnimationListener，它在启动图**开始退场**的那一刻回调 —— 这就是
 * 「用户马上要看到真实画面」的精确时刻，不早不晚。
 *
 * 【为什么由 Dart 发起】native -> Dart 的 invokeMethod 在 Dart 还没
 * setMethodCallHandler 时会丢消息。所以方向反过来：Dart 调 windowVisible，
 * native 要么立刻回答（启动图已经退过场了），要么把 result 挂起，等那一刻再回答。
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null

    /** 启动图已经退场（或已经放行过）——之后来的询问一律立刻回答。 */
    private var windowVisible = false
    private val pending = mutableListOf<MethodChannel.Result>()
    private val handler = Handler(Looper.getMainLooper())

    /** true 表示这台机器走 API 31 的启动图退场回调，onWindowFocusChanged 不再是判据。 */
    private var usingSplashApi = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                splashScreen.setOnExitAnimationListener { view ->
                    // 到这一刻，Flutter 的第一帧已经在底下等着了。先把闸门开掉，
                    // 再让启动图自己淡出 —— 两者重叠，用户看到的是「淡出中数字已经在滚」，
                    // 而不是「先看清一张静止的终值，然后它突然开始动」。
                    windowVisible = true
                    flush(true)
                    ValueAnimator.ofFloat(1f, 0f).apply {
                        duration = EXIT_FADE_MS
                        addUpdateListener { anim -> view.alpha = anim.animatedValue as Float }
                        addListener(object : AnimatorListenerAdapter() {
                            override fun onAnimationEnd(animation: Animator) {
                                view.remove()
                            }
                        })
                        start()
                    }
                }
                usingSplashApi = true
            } catch (t: Throwable) {
                // 个别 ROM 上这个 API 会抛（没接启动图、或者被定制掉）：
                // 退回焦点信号，宁可早一点也不能让闸门卡死。
                usingSplashApi = false
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL,
        )
        ch.setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
            when (call.method) {
                "windowVisible" -> if (windowVisible) {
                    result.success(true)
                } else {
                    pending.add(result)
                    handler.postDelayed(fallback, FALLBACK_MS)
                }
                else -> result.notImplemented()
            }
        }
        channel = ch
        // 自动记账的通道挂在这里而不是别处：configureFlutterEngine 是整个
        // engine 生命周期里注册插件的唯一时机，晚一步 Dart 发起的查询就没人接。
        AutoCaptureChannel.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        // 语音输入同理：识别器要挂 Activity，而 Activity 在 configureFlutterEngine
        // 这一刻才确定下来。晚一步，第一次长按麦克风就没人接。
        VoiceInputChannel.attach(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    /**
     * 麦克风权限的回调转发。
     *
     * 【为什么必须覆写】RECORD_AUDIO 的授权弹窗是系统画的，结果只回到
     * Activity 这个口子。语音通道自己收不到，只能把结果递过去。
     * 不覆写时表现为「点了允许，但什么都没发生」—— 最费解的一种失败。
     */
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        VoiceInputChannel.onPermissionResult(requestCode, grantResults)
    }

    /** 看门狗：系统信号一直不来也必须放行，否则首页永远挂着占位符。 */
    private val fallback = Runnable {
        if (pending.isEmpty()) return@Runnable
        windowVisible = true
        flush(true)
    }

    private fun flush(answer: Boolean) {
        if (pending.isEmpty()) return
        handler.removeCallbacks(fallback)
        val waiters = pending.toList()
        pending.clear()
        for (r in waiters) r.success(answer)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        // 只有拿不到 SplashScreen API 的老系统才用焦点当判据。
        if (usingSplashApi || !hasFocus) return
        windowVisible = true
        flush(true)
    }

    override fun onDestroy() {
        flush(false)
        channel = null
        // 悬浮框挂在 applicationContext 上，不摘掉会在进程里留一份泄漏的窗口。
        AutoCaptureChannel.detach()
        // 识别器持有麦克风，Activity 销毁不摘掉会一直占着录音通路。
        VoiceInputChannel.detach()
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "com.jisuzhang.ledger/entry"
        private const val FALLBACK_MS = 2500L
        private const val EXIT_FADE_MS = 180L
    }
}

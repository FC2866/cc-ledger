package com.jisuzhang.ledger

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * 「聊聊」语音输入的 Dart 侧入口。
 *
 * 【为什么自己写一遍而不是引 speech_to_text 插件】这个项目从 V1 起只依赖
 * 数据库、加密、WebDAV 这几样东西，pubspec 里连一个 UI 插件都没有。语音识别
 * 在 Android 上就是系统自带的 SpeechRecognizer —— 三十行能接完，接进来却要
 * 多背一个第三方包、一套权限声明和一次跨版本行为差异。而且这条通道和
 * auto_capture 用的是同一套写法，维护的人只会看到「又一条通道」。
 *
 * 【为什么 start 要等权限】RECORD_AUDIO 是运行时权限。第一次点麦克风必然
 * 是「没有授权」这条路，如果直接报错，用户会以为功能坏了。这里把 result
 * 挂起，等用户在系统弹窗上点完再回答 —— 对 Dart 侧来说，第一次和第二次
 * 的时序完全一样。
 *
 * 【为什么识别器每次都要新建】SpeechRecognizer 在一次 onError 之后会进入
 * 不可用状态（部分 ROM 上尤其明显），复用它表现为「第二次长按没反应」。
 * 新建一次几十毫秒，代价远小于一个偶发 bug。
 */
object VoiceInputChannel {

    const val CHANNEL = "com.jisuzhang.ledger/voice"

    private const val METHOD_PARTIAL = "onPartial"
    private const val METHOD_RESULT = "onResult"
    private const val METHOD_ERROR = "onError"
    private const val METHOD_STATE = "onState"

    /** 权限请求码。随便一个本模块独占的值。 */
    private const val REQ_AUDIO = 0x5A17

    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private var recognizer: SpeechRecognizer? = null

    /** 正在等权限结果的 start 调用。 */
    private var pendingStart: MethodChannel.Result? = null

    /**
     * 识别器代数。每新建一个识别器就 +1，旧实例的回调一律按代数丢掉。
     *
     * 【V52 为什么必须有它】SpeechRecognizer.cancel() 会**回调自己的
     * onError**（通常是 ERROR_CLIENT，少数 ROM 上给 ERROR_INSUFFICIENT_
     * PERMISSIONS）。而 beginRecognition 的第一件事就是销毁上一个实例 ——
     * 于是每次长按，界面上先收到的不是「开始录音」，而是上一个实例临终
     * 喊的那句错误。用户看到的现象就是：按住不放，横条立刻红字「没有
     * 麦克风权限」，一次都没真正录上。代数不对的回调现在直接丢掉。
     */
    private var generation: Int = 0

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        this.activity = activity
        val ch = MethodChannel(messenger, CHANNEL)
        ch.setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
            try {
                handle(call, result)
            } catch (t: Throwable) {
                result.error("voice_failed", t.message ?: "unknown", null)
            }
        }
        channel = ch
    }

    fun detach() {
        pendingStart = null
        destroyRecognizer()
        channel?.setMethodCallHandler(null)
        channel = null
        activity = null
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAvailable" -> result.success(available())
            "start" -> start(call.argument<String>("locale"), result)
            "stop" -> {
                recognizer?.stopListening()
                result.success(true)
            }
            "cancel" -> {
                destroyRecognizer()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun available(): Boolean {
        val act = activity ?: return false
        return try {
            SpeechRecognizer.isRecognitionAvailable(act.applicationContext)
        } catch (t: Throwable) {
            false
        }
    }

    private fun start(localeTag: String?, result: MethodChannel.Result) {
        val act = activity
        if (act == null) {
            result.error("voice_no_activity", "界面还没准备好", null)
            return
        }
        // 【为什么不在这里用 available() 当硬闸】isRecognitionAvailable() 的
        // 实现是「遍历能处理 ACTION_RECOGNIZE_SPEECH 的服务」。Android 11 起
        // 包可见性没声明就恒返回 false —— 而这条声明一旦漏在某个渠道包里，
        // 用户看到的就是「点了麦克风一点反应都没有」。同一个 API 在少数定制
        // ROM 上也会误报。
        //
        // 所以这里放行，让 createSpeechRecognizer + startListening 自己去试：
        // 真的没有识别服务时，onError(ERROR_CLIENT / ERROR_SERVER) 会在几十
        // 毫秒内把话传回来，提示语由 describeError 给。宁可让一次失败走到
        // 用户能看见的地方，也不要在一个可能撒谎的布尔值上把功能关死。
        if (!hasAudioPermission(act)) {
            // 【V52 旧调用必须先回答】原来这里遇到 pendingStart 非空就报
            // "voice_busy"，把新的这次直接拒掉。而 pendingStart 恰恰会残留：
            // 用户第一次长按弹出授权框、手指一松（Dart 侧发来 stop），
            // 授权框还挂在屏幕上，这次 start 就永远等不到回答。下一次长按
            // 撞上这个僵尸 → 报「上一次授权还没结束」，永远卡死。
            // 现在先把旧的回答掉，再挂上新的。
            pendingStart?.let { stale ->
                pendingStart = null
                stale.success(false)
            }
            pendingStart = result
            act.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQ_AUDIO)
            return
        }
        beginRecognition(act, localeTag)
        result.success(true)
    }

    private fun hasAudioPermission(act: Activity): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return act.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
    }

    /** MainActivity 收到权限回调后转进来。 */
    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != REQ_AUDIO) return
        val waiting = pendingStart ?: return
        pendingStart = null
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            waiting.error("voice_permission_denied", "没有麦克风权限", null)
            return
        }
        val act = activity
        if (act == null) {
            waiting.error("voice_no_activity", "界面还没准备好", null)
            return
        }
        beginRecognition(act, null)
        waiting.success(true)
    }

    /**
     * 权限明明给了却收到 ERROR_INSUFFICIENT_PERMISSIONS 时，重建一次再试。
     *
     * 【为什么这值得特判】这个错误码在不少国产 ROM 上不是「没授权」的意思：
     * 识别服务是另一个进程，它第一次被拉起时可能还没拿到麦克风，于是把
     * 自己的失败原样转给调用方。同一个实例第二次 startListening 又会正常。
     * 用户已经点过「允许」，界面却红字「没有麦克风权限」—— 这种错误提示
     * 比不提示更糟。所以第一次遇到它时静默重建重试，第二次才真的报错。
     */
    private fun retryAfterPermissionError(act: Activity, localeTag: String?): Boolean {
        if (permissionRetried) return false
        permissionRetried = true
        beginRecognition(act, localeTag)
        return true
    }

    private var permissionRetried = false

    /** 本次 start 用的语言标签，重试时原样复用。 */
    private var lastLocaleTag: String? = null

    private fun beginRecognition(act: Activity, localeTag: String?) {
        destroyRecognizer()
        lastLocaleTag = localeTag
        permissionRetried = false
        generation += 1
        val gen = generation
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
            )
            // 边说边出字：长按的那几秒里，横条上要能看到自己说的话在长。
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, normaliseLocale(localeTag))
            putExtra(
                RecognizerIntent.EXTRA_PROMPT,
                act.getString(R.string.voice_input_prompt),
            )
        }
        val created = SpeechRecognizer.createSpeechRecognizer(act)
        created.setRecognitionListener(newListener(act, gen))
        recognizer = created
        created.startListening(intent)
        emitState("listening")
    }

    /**
     * 把 Dart 传来的标签统一成 BCP-47。
     *
     * 识别服务对语言标签很挑剔：传错一个值，部分 ROM 直接回 ERROR_LANGUAGE_
     * UNAVAILABLE，而且不告诉你到底要什么格式。默认给 zh-CN。
     */
    private fun normaliseLocale(tag: String?): String {
        val raw = tag?.trim().orEmpty()
        if (raw.isEmpty()) return Locale.SIMPLIFIED_CHINESE.toLanguageTag()
        return try {
            val parsed = Locale.forLanguageTag(raw)
            if (parsed.language.isEmpty()) {
                Locale.SIMPLIFIED_CHINESE.toLanguageTag()
            } else {
                parsed.toLanguageTag()
            }
        } catch (t: Throwable) {
            Locale.SIMPLIFIED_CHINESE.toLanguageTag()
        }
    }

    /**
     * 拆掉当前识别器。
     *
     * [notifyDart] 为 false 时把代数先推高，让这个实例即将发出的
     * cancel 回声在 listener 里被丢掉 —— 换实例、退出页面都不该让界面
     * 闪一下错误。真正要告诉用户的错误走 onError 原路。
     */
    private fun destroyRecognizer() {
        generation += 1
        val current = recognizer ?: return
        recognizer = null
        try {
            current.cancel()
        } catch (t: Throwable) {
            // 已经停了的识别器再 cancel 会抛，属于常态。
        }
        try {
            current.destroy()
        } catch (t: Throwable) {
            // 同上。
        }
    }

    private fun emitState(state: String) {
        channel?.invokeMethod(METHOD_STATE, mapOf("state" to state))
    }

    private fun firstResult(bundle: Bundle?): String {
        val list = bundle?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
        if (list.isNullOrEmpty()) return ""
        return list[0]?.trim().orEmpty()
    }

    private fun describeError(code: Int): String = when (code) {
        SpeechRecognizer.ERROR_NO_MATCH -> "没听清，再说一次"
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "没听到声音"
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "没有麦克风权限"
        SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT ->
            "识别服务连不上"
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "识别服务正忙，等一下"
        SpeechRecognizer.ERROR_AUDIO -> "录音出错了"
        SpeechRecognizer.ERROR_SERVER -> "识别服务返回失败"
        // 下面两个是「这台机器根本没有可用识别服务」的两种说法。
        // 它们现在能冒到界面上，是因为 start() 不再拿 available() 当硬闸。
        SpeechRecognizer.ERROR_CLIENT -> "这台手机没有语音识别服务"
        SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
        SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> "识别服务不支持中文"
        else -> "没听清，再说一次"
    }

    /**
     * 给第 [gen] 代识别器配一个监听器：只认自己这一代的回调。
     *
     * 【为什么不是单例 listener】旧实例被 cancel 时还会回调 onError，
     * 单例监听器分不清那是谁在说话，只能照单转给 Dart —— 界面就闪红字。
     * 每个实例一个闭包，代数对不上直接 return，问题从根上没了。
     */
    private fun newListener(act: Activity, gen: Int): RecognitionListener =
        object : RecognitionListener {
            private fun stale(): Boolean = gen != generation

            override fun onReadyForSpeech(params: Bundle?) {
                if (stale()) return
                emitState("listening")
            }

            override fun onBeginningOfSpeech() {}

            override fun onRmsChanged(rmsdB: Float) {}

            override fun onBufferReceived(buffer: ByteArray?) {}

            override fun onEndOfSpeech() {
                if (stale()) return
                emitState("transcribing")
            }

            override fun onError(error: Int) {
                if (stale()) return
                // 权限「其实给了」却报没权限：静默重建重试一次（见
                // retryAfterPermissionError 的注释）。重试失败才真的报。
                if (error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS &&
                    hasAudioPermission(act) &&
                    retryAfterPermissionError(act, lastLocaleTag)
                ) {
                    return
                }
                emitState("idle")
                channel?.invokeMethod(
                    METHOD_ERROR,
                    mapOf("code" to error, "message" to describeError(error)),
                )
                destroyRecognizer()
            }

            override fun onResults(results: Bundle?) {
                if (stale()) return
                emitState("idle")
                channel?.invokeMethod(METHOD_RESULT, mapOf("text" to firstResult(results)))
                destroyRecognizer()
            }

            override fun onPartialResults(partialResults: Bundle?) {
                if (stale()) return
                val text = firstResult(partialResults)
                if (text.isEmpty()) return
                channel?.invokeMethod(METHOD_PARTIAL, mapOf("text" to text))
            }

            override fun onEvent(eventType: Int, params: Bundle?) {}
        }
}

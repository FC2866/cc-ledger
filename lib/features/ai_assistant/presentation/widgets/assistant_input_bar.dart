/// 「聊聊」的底部输入区（V30 一期 / V49 加语音）。
///
/// 【为什么不抢焦点】这一页打开是为了看一眼或聊一句，不是为了立刻打字。
/// 进页面就弹键盘会把整屏内容顶上去，用户还没读到空态提示就被键盘挡住了。
///
/// 【V49：左边那颗从「常用语」换成「语音」】原来的闪电图标弹的是八个句式的
/// 弹层，可这八个句子在空态里本来就是一排可点的胶囊 —— 同一个东西给了两个
/// 入口，其中一个还藏在图标后面。腾出来的位置给语音：这颗图标的价值不在于
/// 「多一个入口」，而在于**这一页可以完全不用键盘**。
///
/// 【两种模式的形状】文字模式是「图标 + 输入框 + 发送」；点左侧图标切进语音
/// 模式，整条输入框换成一根横条，按住说话、松手出字，左侧图标变成键盘 ——
/// 它同时是「我在语音模式」的指示灯和「我要回去打字」的出口。识别到的句子
/// **不直接发**，而是填回输入框并切回文字模式：语音识别一定会错一两个字，
/// 让人看一眼再按发送，比替他把错字发出去强。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/utils/feedback_helper.dart';
import '../../../../shared/utils/motion.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../data/voice_input_channel.dart';

class AssistantInputBar extends StatefulWidget {
  const AssistantInputBar({
    super.key,
    required this.controller,
    required this.onSend,
    this.enabled = true,
    this.busy = false,
    this.hint = '说一句话，比如「昨天午饭 28」',
    this.voice,
  });

  final TextEditingController controller;
  final ValueChanged<String> onSend;
  final bool enabled;
  final bool busy;
  final String hint;

  /// 语音通道。测试里传 null 就退化成「没有语音能力」。
  final VoiceInputChannel? voice;

  @override
  State<AssistantInputBar> createState() => _AssistantInputBarState();
}

class _AssistantInputBarState extends State<AssistantInputBar> {
  final FocusNode _focus = FocusNode();
  bool _hasText = false;

  /// 现在是不是语音模式。
  bool _voiceMode = false;

  /// 这台机器到底有没有识别服务。null = 还没问出来。
  bool? _voiceAvailable;

  VoiceInputPhase _phase = VoiceInputPhase.idle;

  /// 边说边出的那半句。
  String _partial = '';

  /// 横条上的一句话提示（没听清、没权限……）。识别成功时清掉。
  String? _notice;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTextChanged);
    _hasText = widget.controller.text.trim().isNotEmpty;
    _bindVoice();
  }

  @override
  void didUpdateWidget(covariant AssistantInputBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
    }
    if (oldWidget.voice != widget.voice) {
      _unbindVoice(oldWidget.voice);
      _bindVoice();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChanged);
    _unbindVoice(widget.voice);
    _holdTimer?.cancel();
    _focus.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    final bool next = widget.controller.text.trim().isNotEmpty;
    if (next == _hasText) return;
    setState(() => _hasText = next);
  }

  void _submit() {
    final String text = widget.controller.text.trim();
    if (text.isEmpty || widget.busy) return;
    widget.controller.clear();
    widget.onSend(text);
  }

  // ---------------------------------------------------------------- 语音通道

  void _bindVoice() {
    final VoiceInputChannel? voice = widget.voice;
    if (voice == null) return;
    voice.onPartial = (String text) {
      if (!mounted) return;
      setState(() => _partial = text);
    };
    voice.onResult = (String text) {
      if (!mounted) return;
      setState(() {
        _phase = VoiceInputPhase.idle;
        _partial = '';
        _notice = text.isEmpty ? '没听清，再说一次' : null;
      });
      if (text.isEmpty) return;
      // 填回输入框并切回文字模式：识别一定有错字，先让人看一眼。
      widget.controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      setState(() {
        _voiceMode = false;
        _hasText = true;
      });
    };
    voice.onError = (String message) {
      if (!mounted) return;
      setState(() {
        _phase = VoiceInputPhase.idle;
        _partial = '';
        _notice = message;
      });
    };
    voice.onPhase = (VoiceInputPhase phase) {
      if (!mounted) return;
      setState(() {
        _phase = phase;
        if (phase == VoiceInputPhase.idle) _partial = '';
      });
    };
    voice.attach();
    voice.isAvailable().then((bool ok) {
      if (!mounted) return;
      setState(() => _voiceAvailable = ok);
    });
  }

  void _unbindVoice(VoiceInputChannel? voice) {
    if (voice == null) return;
    if (_phase != VoiceInputPhase.idle) {
      voice.cancel();
    }
    voice.detach();
  }

  Future<void> _enterVoiceMode() async {
    if (!widget.enabled) return;
    FeedbackHelper.tap();
    _focus.unfocus();
    setState(() {
      _voiceMode = true;
      _notice = null;
      _partial = '';
    });
    // 没问出来过就问一次；问过不支持就别让人白按。
    if (_voiceAvailable == null) {
      final bool ok = await widget.voice?.isAvailable() ?? false;
      if (!mounted) return;
      setState(() => _voiceAvailable = ok);
    }
    if (mounted && _voiceAvailable == false) {
      setState(() => _notice = '这台手机没有语音识别服务');
    }
  }

  void _exitVoiceMode() {
    FeedbackHelper.tap();
    final VoiceInputChannel? voice = widget.voice;
    if (_phase != VoiceInputPhase.idle) {
      voice?.cancel();
    }
    setState(() {
      _voiceMode = false;
      _phase = VoiceInputPhase.idle;
      _partial = '';
      _notice = null;
    });
    _focus.requestFocus();
  }

  Future<void> _startVoice() async {
    final VoiceInputChannel? voice = widget.voice;
    if (voice == null || !widget.enabled || _phase != VoiceInputPhase.idle) {
      return;
    }
    FeedbackHelper.tap();
    setState(() {
      _notice = null;
      _partial = '';
      _phase = VoiceInputPhase.listening;
    });
    final bool started = await voice.start();
    if (!mounted) return;
    if (!started) {
      setState(() {
        _phase = VoiceInputPhase.idle;
        _notice = '没能开始录音，再说一次';
      });
    }
  }

  void _stopVoice() {
    if (_phase != VoiceInputPhase.listening) return;
    setState(() => _phase = VoiceInputPhase.transcribing);
    widget.voice?.stop();
  }

  /// 长按判定阈值：短于它算「点一下」，长于它算「按住说话」。
  static const Duration _holdThreshold = Duration(milliseconds: 400);

  /// 这一次按下是否由自己启动了录音（用来决定抬手要不要停）。
  bool _pressStartedListening = false;

  /// 按住计时器：到点就把这一次按下判成「按住说话」。
  ///
  /// 【为什么用 Timer 而不是时间戳】指针事件的 timeStamp 在真机上可用，
  /// 但测试里手势事件的 timeStamp 恒为 0 —— 按多久都算「点一下」。
  /// Timer 走的是 Flutter 自己的定时器队列，真机与测试（pump 推进虚拟
  /// 时间）都成立，判定只有一处真相。
  Timer? _holdTimer;
  bool _pressIsLong = false;

  /// 【V53 为什么不再用 GestureDetector】
  ///
  /// 改之前横条上同时挂着 onTap 与 onLongPressStart/End/Cancel。两套识别器
  /// 共用一个触点，谁先赢由手势竞技场决定：按住不动的那几百毫秒里，
  /// TapGestureRecognizer 还活着，一旦它先判成点击，LongPress 就被取消，
  /// 于是 onLongPressCancel 直接把原生识别器 destroy 掉 —— 用户看到的是
  /// 「刚按下去就断、提示没听清」。这不是 ROM 抢手势，是我们自己让两套
  /// 识别器打架。
  ///
  /// 现在改成 Listener 收原始指针事件，长短按由自己按时长判：
  /// 按下就开始（点一下也能用），抬手时只有「按住够久」才结束录音；
  /// 短按等于「点一下开始」，录音继续，再点一下收尾。全程只有一个
  /// 状态机，没有竞技场，也就没有半路被取消这件事。
  void _onVoicePointerDown(PointerDownEvent _) {
    if (_phase == VoiceInputPhase.listening) {
      // 第二次按下 = 「点一下」的收尾动作。
      _pressStartedListening = false;
      _stopVoice();
      return;
    }
    if (_phase != VoiceInputPhase.idle) return;
    _pressStartedListening = true;
    _pressIsLong = false;
    _holdTimer?.cancel();
    _holdTimer = Timer(_holdThreshold, () => _pressIsLong = true);
    _startVoice();
  }

  void _onVoicePointerUp(PointerUpEvent _) {
    _holdTimer?.cancel();
    if (!_pressStartedListening) return;
    _pressStartedListening = false;
    // 短按是「点一下开始」，松手不该把录音掐掉；只有按住够久才在松手时结束。
    if (_pressIsLong) _stopVoice();
  }

  void _onVoicePointerCancel(PointerCancelEvent _) {
    _holdTimer?.cancel();
    _pressStartedListening = false;
    if (_phase == VoiceInputPhase.listening) {
      widget.voice?.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool canSend = _hasText && !widget.busy && widget.enabled;

    // 【V51：不再自己刷底色】输入栏现在住在 [PageSurface] 那张微透的纸里，
    // 纸就是它的底色。原来这一层 surfaceBase 是「黑色矩形框」的第二层来源：
    // 页底刷一次、输入栏再刷一次，两层叠起来把底纹盖得干干净净，页脚那片
    // 比页面上半部分明显更黑，像贴了另一块材料上去。
    //
    // 留下的只有一条 hairline：它在这里不是为了「画分隔」，而是为了让输入区
    // 从滚动到底的消息里分出来 —— 一条 0.35 的线比一整块底色便宜，也不会
    // 在纸里再挖出一个洞。
    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: AppTheme.hairlineBorder(scheme, alpha: 0.35),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              PressableScale(
                scale: AppTheme.pressScaleSmall,
                child: IconButton(
                  key: ValueKey<String>(
                    _voiceMode ? 'assistant-keyboard' : 'assistant-voice',
                  ),
                  tooltip: _voiceMode ? '切回打字' : '语音输入',
                  onPressed: widget.enabled
                      ? (_voiceMode ? _exitVoiceMode : _enterVoiceMode)
                      : null,
                  icon: Icon(
                    _voiceMode
                        ? Icons.keyboard_alt_outlined
                        : Icons.mic_none_rounded,
                  ),
                  color: _voiceMode ? scheme.primary : scheme.onSurfaceVariant,
                  visualDensity: VisualDensity.compact,
                ),
              ),
              if (_voiceMode)
                Expanded(child: _buildVoiceStrip(scheme, theme))
              else
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 108),
                    child: TextField(
                      key: const ValueKey<String>('assistant-input'),
                      controller: widget.controller,
                      focusNode: _focus,
                      enabled: widget.enabled,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      keyboardType: TextInputType.text,
                      inputFormatters: <TextInputFormatter>[
                        LengthLimitingTextInputFormatter(120),
                      ],
                      onSubmitted: (String _) => _submit(),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 14,
                        height: 1.35,
                      ),
                      decoration: InputDecoration(
                        hintText: widget.hint,
                        hintMaxLines: 1,
                        isDense: true,
                        filled: true,
                        fillColor: AppTheme.insetFill(scheme, darkAlpha: 0.5),
                        contentPadding:
                            const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        border: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusPill),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusPill),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusPill),
                          borderSide: BorderSide(
                            color: scheme.primary.withValues(alpha: 0.45),
                            width: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              // 语音模式下没有「发出去的东西」，这颗按钮就该让位给横条。
              if (!_voiceMode) ...<Widget>[
                const SizedBox(width: 8),
                _SendButton(
                  busy: widget.busy,
                  enabled: canSend,
                  onTap: _submit,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 语音模式的那根横条：按住说话，松手出字。
  Widget _buildVoiceStrip(ColorScheme scheme, ThemeData theme) {
    final bool listening = _phase == VoiceInputPhase.listening;
    final bool transcribing = _phase == VoiceInputPhase.transcribing;
    final String label;
    if (_notice != null) {
      label = _notice!;
    } else if (listening) {
      label = _partial.isEmpty ? '松手结束' : _partial;
    } else if (transcribing) {
      label = '识别中…';
    } else {
      // 长按被 ROM 抢走的机器上只能点，所以提示里两种说法都给。
      label = '按住说话，或者点一下';
    }

    final Color accent = listening ? scheme.primary : scheme.onSurfaceVariant;

    // 用 Listener 而不是 GestureDetector：横条自己判长短按，不参与手势竞技场
    // （原因见 _onVoicePointerDown 上方那段注释）。behavior 保持 opaque，
    // 整根横条都是可触区，空白处按下也算数。
    return Listener(
      key: const ValueKey<String>('assistant-voice-strip'),
      behavior: HitTestBehavior.opaque,
      onPointerDown: _onVoicePointerDown,
      onPointerUp: _onVoicePointerUp,
      onPointerCancel: _onVoicePointerCancel,
      child: AnimatedContainer(
        duration: motionDuration(context, AppTheme.motionFast),
        curve: AppTheme.motionCurve,
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: listening
              ? scheme.primary.withValues(alpha: 0.12)
              : AppTheme.insetFill(scheme, darkAlpha: 0.5),
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
          border: Border.all(
            color: listening
                ? scheme.primary.withValues(alpha: 0.45)
                : Colors.transparent,
            width: 1.2,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(
              listening
                  ? Icons.graphic_eq_rounded
                  : (transcribing
                      ? Icons.hourglass_bottom_rounded
                      : Icons.mic_none_rounded),
              size: 16,
              color: accent,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.2,
                  fontWeight: listening ? FontWeight.w600 : FontWeight.w500,
                  color: _notice != null ? scheme.error : accent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({
    required this.busy,
    required this.enabled,
    required this.onTap,
  });

  final bool busy;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: AppTheme.motionFast,
      curve: AppTheme.motionCurve,
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: enabled
            ? scheme.primary
            : AppTheme.insetFill(scheme, darkAlpha: 0.5),
        shape: BoxShape.circle,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey<String>('assistant-send'),
          customBorder: const CircleBorder(),
          onTap: enabled ? onTap : null,
          child: Center(
            child: busy
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    Icons.arrow_upward_rounded,
                    size: 19,
                    color: enabled
                        ? scheme.onPrimary
                        : scheme.onSurfaceVariant.withValues(alpha: 0.6),
                  ),
          ),
        ),
      ),
    );
  }
}

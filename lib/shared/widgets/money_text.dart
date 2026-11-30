import 'package:flutter/material.dart';

import '../../app/app_entry_gate.dart';
import '../../app/config/app_theme.dart';
import '../../core/money.dart';
import '../utils/motion.dart';

/// 金额符号策略。
enum MoneySign {
  /// 不带符号：只在负数时补一个负号（`￥12.34` / `−￥12.34`）。
  ///
  /// 与 [negativeOnly] 的差别只剩「用什么色调」那段语义，字符串完全一样 ——
  /// 早先它把负号（ASCII 连字符）写在 ￥ 后面，`￥-600.00` 和同一屏上的
  /// `-￥200.00` 方向相反，读起来要点两下眼。现在全应用只有一种负号排版。
  none,

  /// 永远带符号：`+￥12.34` / `−￥12.34`。收支并排时用它。
  always,

  /// 只有负数带 `−`：`￥12.34` / `−￥12.34`。余额类用它。
  negativeOnly,
}

/// 金额色调。
enum MoneyTone {
  /// 中性：跟随正文色。余额、初始投入这类「不是好坏」的数字。
  neutral,

  /// 收入：绿色（浅色主题下会自动换成更深的一档）。
  income,

  /// 支出 / 亏损：主题的 error 色。
  expense,

  /// 按正负自动判定：正数中性、负数红。净收益、差额这类用。
  auto,
}

/// 全应用统一的金额文本。
///
/// 【为什么要收成一个组件】
/// 之前每处金额都是手写 `Text('￥' + Money.formatCents(x), style: ...)`：
/// 有人记得加 tabularFigures，有人忘了；有人用 `-`，有人用 `−`（U+2212）；
/// 有人把符号写在 ￥ 前面，有人写在后面（`￥-11.50` 和 `−￥11.50` 并存）。
/// 现在统一成后者：负号是 U+2212，永远在 ￥ 之前 —— 钱的正负先于币种，眼睛从左扫过来第一眼就该看见「这是负数」。
/// 结果同一屏上三个金额三种排版，数字在等宽字体下反而对不齐。
///
/// 【不做什么】不负责布局、不负责字号 —— 字号由各页按视觉层级自己定，
/// 传进来的 style 决定字号字重，这里只补三件事：格式、颜色、等宽数字。
class MoneyText extends StatelessWidget {
  const MoneyText(
    this.cents, {
    super.key,
    this.tone = MoneyTone.neutral,
    this.sign = MoneySign.none,
    this.symbol = true,
    this.style,
    this.textAlign,
    this.fitted = true,
    this.maxLines = 1,
    this.textKey,
    this.color,
    this.roll = false,
    this.rollFromZero = false,
    this.rollDuration = AppTheme.motionRoll,
  });

  /// 金额，单位分。
  final int cents;

  final MoneyTone tone;
  final MoneySign sign;

  /// 是否带 `￥`。
  final bool symbol;

  /// 字号 / 字重来源。不给就用 bodyLarge。
  final TextStyle? style;

  final TextAlign? textAlign;

  /// 窄屏保护：金额超出可用宽度时整块等比缩小，而不是省略或溢出。
  /// 12 位金额（￥99,999,999.99）在 320 屏上必须靠它兜住。
  final bool fitted;

  final int maxLines;

  /// 挂在内部 Text 上的 key。
  ///
  /// 不占用 Widget 自身的 key：现有测试都是
  /// `tester.widget<Text>(find.byKey(...)).data`，key 必须在 Text 上才找得到，
  /// 挂在外层 FittedBox 上会让这些断言全部拿到 MoneyText 而类型不符。
  /// 另外摘要卡靠 Text 的 key 变化驱动 AnimatedSwitcher 的淡入淡出，
  /// 那个 key 也只能落在 Text 上。
  final Key? textKey;

  /// 数字变化时是否滚到新值（A2）。
  ///
  /// **默认关**，只在「一屏只有几个数、变化由用户主动触发」的地方打开：
  /// 摘要卡的三个数字、复盘页的对比金额。流水列表一屏十几行、
  /// 每次记完账整表重建，那里开滚动就是十几条动画同时跑，
  /// 既拖帧又让人看不清到底哪笔变了。
  ///
  /// 实现用的是 [TweenAnimationBuilder] 的「首帧落终值、之后从当前值补间」
  /// 行为：初挂载时 begin 被补成 end，不会有「从 0 数上去」的入场；
  /// 只有同一个 Widget 位置上的金额真的变了才滚。全程有限帧，
  /// 不会让 pumpAndSettle 挂死。
  final bool roll;

  /// 首次挂载时是否从 0 滚到真实金额（V27 / M-1）。
  ///
  /// 【为什么单独一个开关】默认的 [roll] 是「值变了才滚」，初挂载直接落
  /// 终值 —— 流水列表里十几行金额每行都从 0 数上来，那是灾难。首页概览卡
  /// 不一样：一屏三个数、一天只看几次，打开时结余从 0 长到真实值，等于用
  /// 260ms 说了一句「这是此刻的存量」，然后立刻停稳，不带任何循环。
  ///
  /// 【为什么起点写死 0 而不用 TweenAnimationBuilder】后者的 begin 在每次
  /// rebuild 都会被补成上一帧的值，想「只滚一次」是做不到的：外层重建一次
  /// 就重新起滚。这里自己拿 controller 管起止点，起点只在 initState 里定一次。
  final bool rollFromZero;

  /// 滚动时长。默认 260ms，比 motionBase 略长一点 ——
  /// 数字位在变，太快会看不清中间过程，反而显得闪。
  final Duration rollDuration;

  /// 直接指定颜色，压过 [tone]。
  ///
  /// 只给「语义上不属于收支」的场合用（转账金额用 onSurfaceVariant 而不是
  /// 正文色，是为了让它退到收支后面）。能用 [tone] 就别用这个。
  final Color? color;

  /// 按 [sign] 拼符号。
  String get text {
    final bool negative = cents < 0;
    final String body = Money.formatCents(cents.abs());
    // 负号用 U+2212（真减号）而不是 ASCII 连字符：等宽字体下两者宽度不同，
    // 减号更宽、和数字的间距更匀；雅黑 / Noto Sans CJK 都带这个字形。
    final String prefix = switch (sign) {
      MoneySign.always => negative ? '−' : '+',
      MoneySign.negativeOnly => negative ? '−' : '',
      MoneySign.none => negative ? '−' : '',
    };
    return symbol ? '$prefix￥$body' : '$prefix$body';
  }

  Color _color(ThemeData theme) {
    final Color? forced = color;
    if (forced != null) return forced;
    final ColorScheme scheme = theme.colorScheme;
    switch (tone) {
      case MoneyTone.neutral:
        return scheme.onSurface;
      case MoneyTone.income:
        return AppTheme.incomeColor(theme.brightness);
      case MoneyTone.expense:
        return scheme.error;
      case MoneyTone.auto:
        return cents < 0 ? scheme.error : scheme.onSurface;
    }
  }

  /// 把某一刻的分值拼成文本。滚动过程中按中间值调，静止时就是 [text]。
  String _textOf(int value) {
    if (value == cents) return text;
    final bool negative = value < 0;
    final String body = Money.formatCents(value.abs());
    final String prefix = switch (sign) {
      MoneySign.always => negative ? '−' : '+',
      MoneySign.negativeOnly => negative ? '−' : '',
      MoneySign.none => negative ? '−' : '',
    };
    return symbol ? '$prefix￥$body' : '$prefix$body';
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TextStyle base =
        style ?? theme.textTheme.bodyLarge ?? const TextStyle();
    final Color color = _color(theme);

    Text render(int value) => Text(
          _textOf(value),
          key: textKey,
          textAlign: textAlign,
          maxLines: maxLines,
          softWrap: false,
          overflow: TextOverflow.clip,
          style: base.copyWith(
            color: color,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        );

    final Widget child = roll
        ? _ValueFlash(
            // 【V26 / V-4 数字余晖】滚数结束时，新值上会掠过一层极淡的白，
            // 260ms 退回。作用不是装饰：滚动的末尾几位数几乎同时停住，
            // 不加这一下，眼睛分不清「停稳了」还是「刚好扫到这里」。
            //
            // 只对 roll 生效 —— roll 本身就是「这个数字刚变过」的信号，
            // 流水列表里那十几行金额每笔都会重建，闪起来就是一屏频闪。
            trigger: cents,
            duration: rollDuration,
            child: _RollText(
              cents: cents,
              duration: rollDuration,
              fromZero: rollFromZero,
              builder: render,
            ),
          )
        : render(cents);
    if (!fitted) return child;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: textAlign == TextAlign.right
          ? Alignment.centerRight
          : Alignment.centerLeft,
      child: child,
    );
  }
}

/// 金额数字的滚动：值变了就从当前值补到新值，必要时从 0 长上来。
///
/// 【为什么不用 TweenAnimationBuilder】试过，不行。它在每次 rebuild 时把
/// tween.begin 补成「上一帧已经播到的值」，所以：
/// - 想「初挂载从 0 滚到真值」只能靠 begin: 0，可那个 0 只生效一帧，
///   下一帧就被覆写成刚播到的那点数 —— 表现是滚到一半卡住不动；
/// - 数据晚到时（先 -- 后有钱）也拿不到「从占位到真值」的那一段。
/// 自己拿 controller + lerp 就没有这两件事：起点在 initState 里定一次，
/// 中途换值只改终点并 forward(from: 0)，当前位置由 _from 记着。
///
/// 【静止条件】只有 reduceMotion 让它直接落终值：数字本身是信息，
/// 减弱动效只该让它瞬间到位，不该让它停在旧值上。
///
/// 【被盖住的那一段】记账页盖上来、切到别的 tab 时，框架会把整棵子树的
/// Ticker 静音。静音期间 controller 的时间轴照走，重新可见的第一帧直接
/// 落在终点 —— 用户看到的就是「金额一点没动」。所以这里自己记住
/// [TickerMode] 的开关：静音期间到的新值只记起点，等回来再补播一次。
class _RollText extends StatefulWidget {
  const _RollText({
    required this.cents,
    required this.duration,
    required this.fromZero,
    required this.builder,
  });

  final int cents;
  final Duration duration;

  /// 首次挂载从 0 起滚（而不是直接落终值）。
  final bool fromZero;

  final Widget Function(int value) builder;

  @override
  State<_RollText> createState() => _RollTextState();
}

class _RollTextState extends State<_RollText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// 本轮滚动的起点值（分）。
  late int _from;

  /// 当前该显示的值（分）。controller 没在跑时就是终值。
  int _value = 0;

  bool _still = false;
  bool _synced = false;

  /// TickerMode 此刻是否允许这棵子树跑动画。
  bool _visible = true;

  /// 静音期间到的新值：记下当时显示的起点，等重新可见时从它补播。
  int? _resumeFrom;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration)
      ..addListener(_tick);
    // 起点默认等于终值：didChangeDependencies 里发现要「从 0 起」时再改。
    _from = widget.cents;
    _value = widget.cents;
  }

  void _tick() {
    final double t = AppTheme.motionCurve.transform(_controller.value);
    final int next = (_from + (widget.cents - _from) * t).round();
    if (next == _value) return;
    setState(() => _value = next);
  }

  /// 静音期间攒下的那次变化，现在补播。
  void _resume() {
    final int? from = _resumeFrom;
    _resumeFrom = null;
    if (from == null || from == widget.cents) return;
    _from = from;
    _value = from;
    _controller.forward(from: 0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 【可见 = 本 tab 被激活 且 本路由在最前】只认 TickerMode 不够：记账页是
    // push 上来的新路由，底下 IndexedStack 的 TickerMode 依然 enabled，金额一
    // 变滚动就在记账页背后跑完，用户返回首页看到的已是终值。
    // ModalRoute.of 读 _ModalScopeStatus（isCurrent），push/返回都会触发本方法。
    // gate：冷启动时启动图还盖着，首屏那几个「从 0 滚到真值」的动效
    // 全在被遮住的几百毫秒里跑完，露出第一眼已是终值。闸门关着时当作
    // 不可见，开门那一下走 _resume 从起点补播（见 app_entry_gate.dart）。
    final bool visible = TickerMode.of(context) &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        AppEntryScope.of(context);
    final bool reShown = visible && !_visible;
    _visible = visible;
    // 【静音时主动停住】静音的 Ticker 不推帧，但时间轴照走 —— 滚动会在
    // 揭开的第一帧直接落到终点。停在这一帧，回来再从当前值补到新值。
    if (!visible) {
      if (_controller.isAnimating) {
        _controller.stop();
        _resumeFrom = _value;
      } else if (!_synced && widget.fromZero && widget.cents != 0) {
        // 【还没起跑就被挡住】首帧要显示起点 0，不能显示终值 —— 否则闸门
        // 开着的那段时间是一屏静止的终值，开门第一下再跳回 0，比没有
        // 动效更难看。这里只改显示值，不 forward：ticker 静音时 forward
        // 是空转，时间轴照走，等于没等。
        _from = 0;
        _value = 0;
        _resumeFrom = 0;
      }
      return;
    }
    // 【信息型动效只认应用内开关】系统动画缩放设成 0 的机型（省电模式、
    // 开发者选项、部分国产 ROM 默认值）会让 disableAnimations 恒为真，
    // 那样首页的数字一辈子都不会滚。金额从 0 数到真实值属于信息，不是
    // 装饰 —— 用 reduceInfoMotion 把这条线和系统开关切开。
    final bool still = reduceInfoMotion(context);
    // 【只有「还没同步过」或「静止条件真的变了」才走这一段】不能写成
    // 「未同步 或 变化」—— 那会在第二次 didChangeDependencies 时
    // 把 fromZero 的从零起滚再播一遍，数据一到就跳回 0。
    if (!_synced) {
      _synced = true;
      _still = still;
      if (still) {
        _controller.stop();
        _value = widget.cents;
        _resumeFrom = null;
        return;
      }
      // 【首帧的从零起滚放在这里】initState 之后马上会走一次
      // didChangeDependencies，且此时 build 还没把第一帧交出去 ——
      // 在这里 forward，观众看到的第一帧就是 0，不会先闪一下真值。
      if (widget.fromZero && widget.cents != 0) {
        _from = 0;
        _value = 0;
        // 静音时 forward 是空转：时间轴照走，重新可见的第一帧直接到终点。
        // 这种情况下只记起点，等 _resume 补播。
        if (!_visible) {
          _resumeFrom = 0;
          return;
        }
        _controller.forward(from: 0);
        return;
      }
    } else if (still != _still) {
      // 系统在设置里切了「减弱动态效果」：只调整这条开关的当前态，
      // 不重放从零起滚 —— 那不是一次数据变化。
      _still = still;
      if (still) {
        _controller.stop();
        _value = widget.cents;
        _resumeFrom = null;
        return;
      }
    }
    if (reShown) _resume();
  }

  @override
  void didUpdateWidget(_RollText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cents == widget.cents) return;
    if (_still) {
      _value = widget.cents;
      return;
    }
    // 从「此刻正显示的值」接着滚：中途再变一次不会跳回起点。
    _from = _value;
    if (!_visible) {
      // 静音时 forward 也是空转：时间轴照走，一帧都画不出来。
      _resumeFrom = _value;
      return;
    }
    _resumeFrom = null;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_value);
}

/// 数值变化时在文字上掠过一层白光（V26 / V-4）。
///
/// 用 Stack 叠一层 [DecoratedBox] 而不是去改 [Text] 的颜色：改颜色会把
/// 逐帧重建推进文字排版（[Text] 的 style 变了就是新段落），而这一层只是
/// 一块纯色，跟着一个 controller 变 alpha，连 Layout 都不跑。
///
/// 静止条件与 [SheenSweep] 一致：reduceMotion 或关掉玻璃时直接返回 child，
/// 不建 controller 的帧。
class _ValueFlash extends StatefulWidget {
  const _ValueFlash({
    required this.trigger,
    required this.duration,
    required this.child,
  });

  final int trigger;
  final Duration duration;
  final Widget child;

  @override
  State<_ValueFlash> createState() => _ValueFlashState();
}

class _ValueFlashState extends State<_ValueFlash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _still = true;
  bool _synced = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool still = reduceInfoMotion(context);
    if (_synced && still == _still) return;
    _synced = true;
    _still = still;
    if (still) {
      _controller.stop();
      _controller.value = 1;
    }
  }

  @override
  void didUpdateWidget(_ValueFlash oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 初挂载不闪：只认「同一个位置上的值变了」。
    if (!_still && oldWidget.trigger != widget.trigger) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_still) return widget.child;
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (BuildContext _, Widget? __) {
                  final double left = 1 - _controller.value;
                  if (left <= 0) return const SizedBox.shrink();
                  // 8% 是上限：再高一点，白字（深色主题的余额）会整块发灰，
                  // 而这块本来就是「亮了一下」，不是「变白了」。
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08 * left),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

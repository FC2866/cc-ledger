import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';
import '../../core/utils/amount_input_controller.dart';
import '../utils/feedback_helper.dart';
import '../utils/motion.dart';
import 'calculator_display.dart';

/// 按键语义，决定配色与字号。
enum KeypadKeyKind {
  /// 0-9。
  digit,

  /// 小数点。
  dot,

  /// + / -。
  operator,

  /// 退格与清空。
  function,

  /// 右下角常驻主按键。
  primary,
}

/// 自定义极速数字键盘（4 列 × 4 行）。
///
/// 布局固定为（指令 21 调整底行，指令 26 把主键改成纯 "="）：
/// ```
/// 7  8  9  ⌫
/// 4  5  6  C
/// 1  2  3  +
/// -  0  .  =
/// ```
///
/// 底行把 `-` 放到最左、`.` 紧贴右下角 "="：负号是减法表达式的开头，
/// 放最左和 `+` 形成一条斜向的运算符轴；小数点紧挨主键，
/// 意味着「0 → . → =」这三个最高频的动作连成一条右下角的直线。
///
/// 刻意不用系统软键盘：记账只需要 16 个键，
/// 系统键盘会占掉半屏、还会把候选栏和 emoji 一起塞进来。
/// 也不接管焦点、不弹 TextField —— 输入状态全在 [AmountInputController] 里，
/// 这样点击响应是纯 setState 级别的，没有输入法往返延迟。
class CustomKeypad extends StatelessWidget {
  const CustomKeypad({
    super.key,
    required this.controller,
    this.onTextInput,
    this.onDelete,
    this.onClear,
    this.onFold,
    this.rowHeight = 62,
    this.gap = 10,
    this.padding = const EdgeInsets.fromLTRB(14, 0, 14, 14),
    this.enabled = true,
    this.hidden = false,
  });

  /// 输入状态。键盘只发信号，字符串怎么长由 controller 决定。
  final AmountInputController controller;

  /// 数字 / 小数点 / 运算符被按下。
  final ValueChanged<String>? onTextInput;

  /// 退格被按下。
  final VoidCallback? onDelete;

  /// 清空被按下。
  final VoidCallback? onClear;

  /// 主键 "=" 被按下，表达式已经折叠成结果。
  final VoidCallback? onFold;

  final double rowHeight;
  final double gap;
  final EdgeInsetsGeometry padding;

  /// 整块键盘是否可用。
  ///
  /// 记账页在落库期间会把它置 false：主键变灰后，连点十下也只会有一次
  /// 提交。数字键照旧可点 —— 保存失败回来后用户还得继续改金额。
  final bool enabled;

  /// 折叠态：键盘整体从布局里消失（不是透明、不是压到 0 高度）。
  ///
  /// 用 ExcludeSemantics + SizedBox.shrink 而不是 Offstage/Visibility：
  /// Offstage 仍然占着 State 和动画资源，而折叠时这 16 个键一个都不该
  /// 被读到、被点到、被算进任何 Layout —— 视障用户滑一遍不该听见
  /// 「7 8 9 退格…」然后再也点不到它们。
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    if (hidden) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: ListenableBuilder(
        listenable: controller,
        builder: (BuildContext context, Widget? _) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _row(<Widget>[
                _digit('7'),
                _digit('8'),
                _digit('9'),
                _backspace(),
              ]),
              SizedBox(height: gap),
              _row(<Widget>[
                _digit('4'),
                _digit('5'),
                _digit('6'),
                _clear(),
              ]),
              SizedBox(height: gap),
              _row(<Widget>[
                _digit('1'),
                _digit('2'),
                _digit('3'),
                _operator('+'),
              ]),
              SizedBox(height: gap),
              _row(<Widget>[
                _operator('-'),
                _digit('0'),
                _dot(),
                _primary(context),
              ]),
            ],
          );
        },
      ),
    );
  }

  Widget _row(List<Widget> children) {
    return SizedBox(
      height: rowHeight,
      child: Row(
        children: <Widget>[
          for (var i = 0; i < children.length; i++) ...<Widget>[
            if (i > 0) SizedBox(width: gap),
            Expanded(child: children[i]),
          ],
        ],
      ),
    );
  }

  // -------------------------------------------------------------- 按键工厂

  Widget _digit(String label) => _Key(
        key: ValueKey<String>('keypad-$label'),
        label: label,
        kind: KeypadKeyKind.digit,
        onPressed: () => _emit(label),
      );

  Widget _operator(String label) => _Key(
        key: ValueKey<String>('keypad-$label'),
        label: label,
        kind: KeypadKeyKind.operator,
        onPressed: () => _emit(label),
      );

  Widget _dot() => _Key(
        key: const ValueKey<String>('keypad-dot'),
        label: '.',
        kind: KeypadKeyKind.dot,
        onPressed: () => _emit('.'),
      );

  Widget _backspace() => _Key(
        key: const ValueKey<String>('keypad-backspace'),
        icon: Icons.backspace_outlined,
        semanticLabel: '退格',
        kind: KeypadKeyKind.function,
        onPressed: () {
          controller.delete();
          onDelete?.call();
        },
      );

  Widget _clear() => _Key(
        key: const ValueKey<String>('keypad-clear'),
        label: 'C',
        semanticLabel: '清空',
        kind: KeypadKeyKind.function,
        onPressed: () {
          controller.clear();
          onClear?.call();
        },
      );

  /// 主按键固定是 "="。
  ///
  /// 以前这里是「完成」→ 直接落库，于是想收起键盘的人一按就把账记了；
  /// 更糟的是它挤在 16 个键的角落，是整屏最容易误触的坐标之一。
  /// 现在提交只走页面底部那条常驻的全宽按钮，主键只负责一件事：
  /// 把表达式折叠成结果。没有运算符可折时置灰 —— 它此时确实无事可做。
  Widget _primary(BuildContext context) {
    final bool canPress = enabled && controller.canFold;

    return _Key(
      key: const ValueKey<String>('keypad-primary'),
      label: '=',
      semanticLabel: '计算',
      kind: KeypadKeyKind.primary,
      enabled: canPress,
      onPressed: () {
        controller.fold();
        onFold?.call();
      },
    );
  }

  void _emit(String text) {
    controller.append(text);
    onTextInput?.call(text);
  }
}

/// 金额显示屏：大字金额 + 展开 / 收起箭头，整条都是热区。
///
/// 从 [AmountPad] 里拆出来，是因为记账页把键盘改成了底部浮层：
/// 显示屏留在页头常驻（键盘盖不住它），键盘单独滑上来。
class AmountDisplayBar extends StatelessWidget {
  const AmountDisplayBar({
    super.key,
    required this.controller,
    this.errorText,
    this.expanded = false,
    this.onTap,
  });

  /// 输入状态。显示屏只是它的投影。
  final AmountInputController controller;

  /// 提交校验失败时的红字，显示在金额下方。
  final String? errorText;

  /// 键盘是否正展开。决定箭头朝向与字号（展开用大字，收起用紧凑版）。
  final bool expanded;

  /// 点了金额条。传了才显示右侧箭头 —— 组件自己不改状态，它只是按钮。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      expanded: expanded,
      label: onTap == null ? null : (expanded ? '金额，点击收起键盘' : '金额，点击展开键盘'),
      child: GestureDetector(
        key: const ValueKey<String>('amount-bar'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        // 整条热区都在：记账时手指找的是数字，不是右上角的箭头，
        // 让数字本身可点比在旁边加一个 24px 的靶子稳得多。
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: ListenableBuilder(
                listenable: controller,
                builder: (BuildContext context, Widget? _) {
                  return CalculatorDisplay(
                    expression: controller.expression,
                    cents: controller.cents,
                    errorText: errorText,
                    compact: !expanded,
                  );
                },
              ),
            ),
            if (onTap != null)
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 16),
                // 【图标带字（V12）】原来只有一个 24px 的箭头。键盘展开后
                // 底部主按钮的语义变成了「确定金额」，收起不再是唯一出口；
                // 但这个箭头仍是「金额还没输完、先下去看一眼分类」的第二出口，
                // 留一个光秃秃的箭头在那儿，用户猜不出它往哪边收。
                // 加两个字，成本是一行文字，收益是这条路不用试。
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      expanded ? '收起' : '展开',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                    Icon(
                      expanded
                          ? Icons.keyboard_arrow_down_rounded
                          : Icons.keyboard_arrow_up_rounded,
                      size: 18,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 显示屏 + 键盘的组合体（键盘内嵌在显示屏下方）。
///
/// 记账页不再用它 —— 那边键盘是底部浮层，用的是 [AmountDisplayBar]。
/// 保留这个组合体给「键盘常驻」的场景与键盘单测：
/// 一个组件挂上去就能敲字、看结果。
class AmountPad extends StatefulWidget {
  const AmountPad({
    super.key,
    this.controller,
    this.errorText,
    this.onChanged,
    this.onFold,
    this.rowHeight = 62,
    this.padding = const EdgeInsets.fromLTRB(14, 0, 14, 14),
    this.enabled = true,
    this.hidden = false,
    this.onExpand,
  });

  /// 外部可注入 controller（便于回填编辑）。不传则内部自建并负责释放。
  final AmountInputController? controller;

  final String? errorText;

  /// 表达式或结果变化。
  final ValueChanged<int?>? onChanged;

  /// 主键 "=" 被按下，表达式已折叠成结果。
  final VoidCallback? onFold;

  final double rowHeight;

  /// 键盘内边距。折叠态下要把底部留白一起收掉，所以透传。
  final EdgeInsetsGeometry padding;

  /// 提交中时置 false：主键变灰，连点不会重复落库。
  final bool enabled;

  /// 折叠态：只留金额显示屏，键盘整块不参与布局。
  final bool hidden;

  /// 点了金额条。传了就显示右侧箭头（折叠时朝上、展开时朝下），
  /// 并由外层决定是展开还是收起 —— 组件自己不改状态，它只是按钮。
  final VoidCallback? onExpand;

  @override
  State<AmountPad> createState() => _AmountPadState();
}

class _AmountPadState extends State<AmountPad> {
  late final AmountInputController _controller =
      widget.controller ?? AmountInputController();
  late final bool _ownsController = widget.controller == null;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_handleChange);
  }

  @override
  void dispose() {
    _controller.removeListener(_handleChange);
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  void _handleChange() {
    widget.onChanged?.call(_controller.cents);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        AmountDisplayBar(
          controller: _controller,
          errorText: widget.errorText,
          expanded: !widget.hidden,
          onTap: widget.onExpand,
        ),
        CustomKeypad(
          controller: _controller,
          onFold: widget.onFold,
          rowHeight: widget.rowHeight,
          padding: widget.padding,
          enabled: widget.enabled,
          hidden: widget.hidden,
        ),
      ],
    );
  }
}

/// 单个按键。
///
/// 反馈分三层：颜色（按下变深）、缩放（0.93）、触感（lightImpact）。
/// 只用 AnimatedScale 而不上更花的效果 —— 键盘要的是「确认感」，
/// 不是「表演感」，一秒要按十次的东西经不起长动画。
class _Key extends StatefulWidget {
  const _Key({
    super.key,
    this.label,
    this.icon,
    this.semanticLabel,
    required this.kind,
    required this.onPressed,
    this.enabled = true,
  });

  final String? label;
  final IconData? icon;
  final String? semanticLabel;
  final KeypadKeyKind kind;
  final VoidCallback onPressed;
  final bool enabled;

  @override
  State<_Key> createState() => _KeyState();
}

class _KeyState extends State<_Key> {
  bool _pressed = false;

  bool get _active => widget.enabled;

  void _setPressed(bool value) {
    if (!_active || _pressed == value) return;
    setState(() => _pressed = value);
  }

  void _handleTap() {
    if (!_active) return;
    // 统一走 FeedbackHelper：桌面 / Web 上静默跳过，不给主链路添异常。
    FeedbackHelper.tap();
    widget.onPressed();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = _palette(scheme);

    final content = widget.icon != null
        ? Icon(widget.icon, size: AppTheme.iconLg, color: palette.foreground)
        : Text(
            widget.label ?? '',
            style: TextStyle(
              fontSize: widget.kind == KeypadKeyKind.primary ? 20 : 23,
              fontWeight: widget.kind == KeypadKeyKind.primary
                  ? FontWeight.w600
                  : FontWeight.w500,
              color: palette.foreground,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          );

    return Semantics(
      button: true,
      enabled: _active,
      label: widget.semanticLabel ?? widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: _handleTap,
        // 时长走 motionFast 并过 motionDuration：以前这里是写死的 90ms，
        // 「减少动效」开了也照旧缩放，且 90 不在任何一档上，按下去比
        // 页面里其它按压反馈快 30ms，手感是两套。
        child: AnimatedScale(
          scale: _pressed ? 0.93 : 1,
          duration: motionDuration(context, AppTheme.motionFast),
          curve: Curves.easeOut,
          child: AnimatedContainer(
            duration: motionDuration(context, AppTheme.motionFast),
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              color: _pressed ? palette.pressed : palette.background,
              borderRadius: BorderRadius.circular(AppTheme.radiusField),
            ),
            alignment: Alignment.center,
            child: content,
          ),
        ),
      ),
    );
  }

  _KeyPalette _palette(ColorScheme scheme) {
    // 按键底色不跟 surfaceContainerHighest 走：那个值会被 ColorScheme.fromSeed
    // 算出一堆中间灰，深色模式下按键与页面底几乎同色，键盘「消失」在背景里。
    // 这里用主题里手写的两级色阶（#1E1E1E / #2C2C2C），按下态只提亮一级，
    // 在深色里够看清、又不至于像一块亮斑。
    final Brightness brightness = scheme.brightness;
    final Color keyColor = AppTheme.keypadKeyColor(brightness);
    final Color pressedColor = AppTheme.keypadPressedColor(brightness);

    if (!_active) {
      return _KeyPalette(
        background: keyColor.withValues(alpha: 0.45),
        pressed: keyColor.withValues(alpha: 0.45),
        foreground: scheme.onSurface.withValues(alpha: 0.3),
      );
    }
    switch (widget.kind) {
      case KeypadKeyKind.digit:
        return _KeyPalette(
          background: keyColor,
          pressed: pressedColor,
          foreground: scheme.onSurface,
        );
      case KeypadKeyKind.dot:
        return _KeyPalette(
          background: keyColor,
          pressed: pressedColor,
          foreground: scheme.onSurface,
        );
      // 【和功能键同一套灰阶】以前运算符读 secondaryContainer，深色是
      // #3A3357、浅色是 #E6DEFF —— 一块紫灰键夹在灰键盘中间，像从别的
      // 应用里截过来的。运算符和退格都是「次要动作」，用同一个槽色，
      // 只靠字色分档：运算符是正文色（要读得清），退格是次要色。
      case KeypadKeyKind.operator:
        return _KeyPalette(
          background: pressedColor,
          pressed: keyColor,
          foreground: scheme.onSurface,
        );
      case KeypadKeyKind.function:
        return _KeyPalette(
          background: pressedColor,
          pressed: keyColor,
          foreground: scheme.onSurfaceVariant,
        );
      case KeypadKeyKind.primary:
        return _KeyPalette(
          background: scheme.primary,
          pressed: scheme.primary.withValues(alpha: 0.82),
          foreground: scheme.onPrimary,
        );
    }
  }
}

class _KeyPalette {
  const _KeyPalette({
    required this.background,
    required this.pressed,
    required this.foreground,
  });

  final Color background;
  final Color pressed;
  final Color foreground;
}

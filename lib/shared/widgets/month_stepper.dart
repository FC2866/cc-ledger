import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';

/// 月份步进器（C3）。
///
/// 【为什么抽出来】改之前有两套：首页摘要卡里是 32×32 的紧凑箭头，复盘页把
/// 两个 48 的 IconButton 塞进了 AppBar 的 actions —— 同一个「看哪个月」的动作，
/// 两页的点击区、字号、位置全不一样，来回翻的时候手指要重新找。
///
/// 【为什么复盘页从 AppBar 挪到正文】AppBar 里的月份会被标题挤：标题长一点
/// （比如以后加副标题），月份就开始省略；而且右侧两个 48 的按钮占掉 96px，
/// 320 窄屏上「2026 年 12 月」放不下。放到正文顶部，宽度归自己，还能和
/// 下面那块趋势图左对齐 —— 它本来就是在给那张图选月份。
class MonthStepper extends StatelessWidget {
  const MonthStepper({
    super.key,
    required this.label,
    required this.onPrev,
    required this.onNext,
    this.prevKey,
    this.labelKey,
    this.nextKey,
    this.trailing,
    this.onLabelTap,
    this.labelTooltip,
    this.prevEnabled = true,
    this.nextEnabled = true,
    this.prevSemanticLabel,
    this.nextSemanticLabel,
  });

  /// 已经排好版的月份文本，例如「2026 年 12 月」。
  ///
  /// 不给 year/month 两个 int：两处的分隔与写法完全一样，但调用方可能想
  /// 加「本月」后缀之类的标记，留一个字符串口子比猜需求便宜。
  final String label;

  final VoidCallback onPrev;
  final VoidCallback onNext;

  /// 三个 key 由调用方指定：首页与复盘页的历史 key 不一样，
  /// 硬编码一套会让另一套的测试全红。
  final Key? prevKey;
  final Key? labelKey;
  final Key? nextKey;

  /// 右侧附加位（复盘页暂时不用，留给以后放「回到本月」）。
  final Widget? trailing;

  /// 点月份文字时做什么（V5：传了就支持「点标签回到本月」）。
  ///
  /// 不给就还是纯文字。首页与复盘页只在「当前不是本月」时传 ——
  /// 已经在本月了再点一次没有任何变化，可点的外观只会让人以为坏了。
  final VoidCallback? onLabelTap;

  /// 月份文字的长按提示（只在 [onLabelTap] 非空时生效）。
  final String? labelTooltip;

  /// 是否允许继续往前 / 往后翻（V19）。
  ///
  /// 复盘页只能看过去：已经在本月时「下一月」是死路，箭头变灰比点了没反应
  /// 诚实 —— 点了没反应会让人以为按钮坏了，或者以为数据没加载出来。
  final bool prevEnabled;
  final bool nextEnabled;

  /// 左右箭头的无障碍名（V19：年口径下要念「上一年」）。
  ///
  /// 空则按 enabled 退回月口径的说法；禁用时统一念「到头了」——
  /// 只留空的话读屏用户不知道这颗按钮是失效了还是没加载出来。
  final String? prevSemanticLabel;
  final String? nextSemanticLabel;

  String get _prevLabel =>
      !prevEnabled ? '已经是最早的时间' : (prevSemanticLabel ?? '上一月');
  String get _nextLabel =>
      !nextEnabled ? '已经是最新的时间' : (nextSemanticLabel ?? '下一月');

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _ArrowButton(
          icon: Icons.chevron_left_rounded,
          semanticLabel: _prevLabel,
          buttonKey: prevKey,
          onTap: prevEnabled ? onPrev : null,
        ),
        // 两个箭头固定吃掉 64px，剩下的才归文字。窄屏（320）上
        // 「2026 年 12 月」正好差几像素：用 ellipsis 会变成「2026 年 1…」，
        // 读不出是哪个月；用 scaleDown 则是整句按比例缩一点，信息完整，
        // 代价只是字号小半号。月份是这一屏的时间锚点，完整性优先。
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: _label(text),
          ),
        ),
        _ArrowButton(
          icon: Icons.chevron_right_rounded,
          semanticLabel: _nextLabel,
          buttonKey: nextKey,
          onTap: nextEnabled ? onNext : null,
        ),
        if (trailing != null) trailing!,
      ],
    );
  }

  /// 月份文字本体。
  ///
  /// key 始终挂在 [Text] 上而不是外面的 InkWell：测试按 key 取的是
  /// 「这段文字怎么排的」（titleSmall / maxLines / scaleDown），
  /// 换成取 InkWell 就得先绕一层，断言也跟着变脆。
  Widget _label(TextTheme text) {
    final Widget body = Text(
      label,
      key: labelKey,
      maxLines: 1,
      softWrap: false,
      style: text.titleSmall,
    );
    final VoidCallback? tap = onLabelTap;
    if (tap == null) return body;
    return Tooltip(
      message: labelTooltip ?? '回到本月',
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        onTap: tap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
          child: body,
        ),
      ),
    );
  }
}

class _ArrowButton extends StatelessWidget {
  const _ArrowButton({
    required this.icon,
    required this.semanticLabel,
    required this.buttonKey,
    required this.onTap,
  });

  final IconData icon;
  final String semanticLabel;
  final Key? buttonKey;

  /// null 表示到头了：再往前没有可看的月份（比如已经是本月）。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: buttonKey,
      icon: Icon(icon, size: 20),
      tooltip: semanticLabel,
      visualDensity: VisualDensity.compact,
      // 默认 IconButton 有 48 的最小点击区，两个箭头就吃掉 96。
      // 这里写 32：箭头本身不承载信息，只是翻页扳机。
      // 注意 M3 的 IconButton 自带 40 的最小触摸区，实际渲染是 40×40
      // （month_stepper_test 钉的就是这个 40）—— 想真到 32 得连
      // materialTapTargetSize 一起改，那会把无障碍点击区压到不达标。
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      onPressed: onTap,
    );
  }
}

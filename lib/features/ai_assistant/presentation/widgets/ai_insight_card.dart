import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/utils/motion.dart';
import '../../domain/ai/ai_client.dart';
import '../../domain/ai/ai_result.dart';
import '../../domain/ai/ai_task.dart';
import 'ai_card_header.dart';

/// 一次 AI 分析的展示卡（V32）。
///
/// 【为什么这张卡只摆不算】数字在 AiFactTable.render 那一步就已经填进句子了，
/// 到这里只剩字符串。和 budget_pace_card 一样，UI 碰数字就会出「卡片说 3200、
/// 复盘页说 3150」这种事故。
///
/// 【失败时显示什么】一行灰字，不弹框、不挡住别的消息。这是可选的增强层，
/// 它坏了不该让整页看起来像出了故障。
///
/// 【为什么等待时画灰条而不是转圈】转圈只回答「在等」，灰条还回答「等的是
/// 三行字」。这张卡的高度会在结果到达时变化（三行文字比转圈高），如果等待
/// 阶段只放一个 20 高的圈，结果一到整块往上窜 —— 用户正在读上面那张卡，
/// 却被顶走了。按大致的行数占位，变化就只剩「灰条变成字」。
/// 灰条不扫光：扫光是循环动画，会让 pumpAndSettle 永远等不到静止帧，
/// 而这张卡是可能长时间存在的状态，不值得为它让整个测试体系让步。
class AiInsightCard extends StatelessWidget {
  const AiInsightCard({
    super.key,
    required this.task,
    required this.status,
    this.insight,
    this.failure,
    this.onRetry,
  });

  final AiTask task;
  final AiCardStatus status;
  final AiInsight? insight;
  final AiFailure? failure;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool loading = status == AiCardStatus.running;
    final Duration swap = motionDuration(context, AppTheme.motionBase);

    return Container(
      key: ValueKey<String>('ai-card-' + task.id),
      decoration: AppTheme.panelDecoration(scheme),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // 标题行的高度必须和其它卡（预算水位、对比微图）一致：16 的图标、
          // 6 的间隔、w600 的正文。右侧的刷新按钮压在 32×32 里而不是默认的
          // 48×48 —— 48 会把这一行撑到比同排其它卡高 16dp，一排卡片就对不齐。
          AiCardHeader(
            icon: Icons.auto_awesome_rounded,
            title: task.label,
            iconTint: loading ? scheme.onSurfaceVariant : scheme.primary,
            trailing: !loading && onRetry != null
                ? SizedBox(
                    width: 32,
                    height: 32,
                    child: IconButton(
                      key: ValueKey<String>('ai-card-retry-' + task.id),
                      onPressed: onRetry,
                      tooltip: '重新分析',
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 32,
                        height: 32,
                      ),
                      iconSize: 17,
                      icon: Icon(
                        Icons.refresh_rounded,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : null,
          ),
          const SizedBox(height: 4),
          // 三段内容高度不同，直接换 Widget 会让卡片高度突跳。
          // AnimatedSize 收高度、AnimatedSwitcher 收内容，两者时长一致，
          // 读起来是「这一块自己换了内容」而不是「页面重排了一次」。
          AnimatedSize(
            duration: swap,
            curve: AppTheme.motionCurve,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: swap,
              switchInCurve: AppTheme.motionCurve,
              switchOutCurve: AppTheme.motionCurveSoft,
              layoutBuilder: (Widget? current, List<Widget> previous) => Stack(
                alignment: Alignment.topLeft,
                children: <Widget>[
                  ...previous,
                  if (current != null) current,
                ],
              ),
              child: KeyedSubtree(
                key: ValueKey<String>(loading
                    ? 'running'
                    : (status == AiCardStatus.failed ? 'failed' : 'done')),
                child: loading
                    ? _Placeholder(theme: theme)
                    : (status == AiCardStatus.failed
                        ? Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: _line(
                              theme,
                              _failureText(failure),
                              muted: true,
                            ),
                          )
                        : (insight == null
                            ? Padding(
                                padding: const EdgeInsets.only(bottom: 2),
                                child: _line(theme, _failureText(null),
                                    muted: true),
                              )
                            : _content(theme, scheme, insight!))),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(ThemeData theme, ColorScheme scheme, AiInsight data) {
    final List<Widget> out = <Widget>[];
    if (data.headline.isNotEmpty) {
      out.add(Text(
        data.headline,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w600,
          height: 1.4,
        ),
      ));
      out.add(const SizedBox(height: 6));
    }
    for (final String point in data.points) {
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // 圆点跟着首行字的中线走（4 的直径 + 6 的偏移 = 行高 1.45 时的
            // 视觉中线），不再写死 top: 6 —— 那样字号一变就偏高偏低。
            Padding(
              padding: const EdgeInsets.only(top: 7, right: 7),
              child: Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.55),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Expanded(child: _line(theme, point)),
          ],
        ),
      ));
    }
    final bool hasFoot = data.degraded || data.usedFacts.isNotEmpty;
    if (hasFoot) {
      out.add(Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Container(
          padding: const EdgeInsets.only(top: 6),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.35),
                width: 0.8,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (data.degraded)
                Text(
                  '部分内容没通过校验，已省略',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    height: 1.3,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                  ),
                ),
              if (data.usedFacts.isNotEmpty)
                Text(
                  '基于 ' + data.usedFacts.length.toString() + ' 项本地数据，未上传流水明细',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    height: 1.3,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                  ),
                ),
            ],
          ),
        ),
      ));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: out,
    );
  }

  Widget _line(ThemeData theme, String text, {bool muted = false}) {
    return Text(
      text,
      style: theme.textTheme.bodyMedium?.copyWith(
        height: 1.45,
        color: muted ? theme.colorScheme.onSurfaceVariant : null,
      ),
    );
  }

  static String _failureText(AiFailure? failure) {
    switch (failure) {
      case AiFailure.notConfigured:
        return '还没配好，去设置里填一下模型地址和 key';
      case AiFailure.network:
        return '这次没连上，再点一次试试';
      case AiFailure.badResponse:
        return '这次没分析出可信的结论';
      case null:
        return '这次没分析出来';
    }
  }
}

/// 等待中的占位：三条灰条 + 一行说明。
///
/// 三条宽度递减，读起来像「三句话正在写」；不用 SkeletonBox 是因为它会扫光，
/// 而这里是可能停留十几秒的真实等待状态。
class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.theme});

  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = theme.colorScheme;
    Widget bar(double widthFactor, double height) => FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: widthFactor,
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: AppTheme.insetFill(scheme, darkAlpha: 0.45),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        bar(0.92, 10),
        const SizedBox(height: 8),
        bar(0.78, 10),
        const SizedBox(height: 8),
        bar(0.55, 10),
        const SizedBox(height: 10),
        Text(
          '正在分析…',
          style: theme.textTheme.bodySmall?.copyWith(
            fontSize: 11,
            height: 1.3,
            color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
          ),
        ),
      ],
    );
  }
}

enum AiCardStatus { running, done, failed }

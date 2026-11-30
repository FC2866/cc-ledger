import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/utils/motion.dart';
import '../../../../shared/widgets/entry_fade.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../domain/ai/ai_task.dart';

/// 三个固定 AI 按钮（V32）。
///
/// 【为什么是按钮而不是聊天】聊天路径不联网是硬约束。这三个按钮的输入空间
/// 有限且已知，每一个都能穷举测试；自由问答的输入空间无限，你永远不知道
/// 下一次会问出什么、消耗多少 token、得到什么。
///
/// 【为什么关着也显示】隐藏会让人以为没这个功能。变灰 + 点击时提示去设置，
/// 用户才知道「有，但还没开」。
///
/// 【为什么形状和快捷胶囊一模一样】这一页上「能点的小东西」只有一种形状。
/// 之前这颗按钮是自己写的 border + 7px 竖内边距 + 13px 图标，摆在
/// quick_action_chips 旁边像是另一套设计语言：同样 999 圆角，一个是有底有
/// 描边的实心槽，一个是描边加淡色块，图标一个 15 一个 13，行高差 2dp ——
/// 单看都还行，并排就是「没对齐」。现在统一走 AppTheme.insetDecoration，
/// 内边距、图标尺寸、字号全部照抄 _Chip，差别只剩颜色（AI 用主色图标，
/// 快捷词用中性图标），层级靠颜色表达而不是靠另一套几何。
class AiActionBar extends StatelessWidget {
  const AiActionBar({
    super.key,
    required this.enabled,
    required this.runningTask,
    required this.onRun,
    this.tasks = const <AiTask>[
      AiTask.analyzeBill,
      AiTask.findIssues,
      AiTask.saveTips,
    ],
    this.padding = EdgeInsets.zero,
  });

  /// 配置齐了没有。false 时按钮仍是同一个形状，只是颜色退到中性，
  /// 点击走 onRun 让上层提示去设置。
  final bool enabled;

  /// 正在跑的任务；null = 没有在跑。跑的时候只禁这一个按钮。
  final AiTask? runningTask;

  final ValueChanged<AiTask> onRun;
  final List<AiTask> tasks;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (tasks.isEmpty) return const SizedBox.shrink();
    final bool reduced = reduceMotion(context);
    return Padding(
      padding: padding,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          for (int i = 0; i < tasks.length; i++)
            EntryFade(
              index: i,
              enabled: !reduced,
              child: _AiButton(
                task: tasks[i],
                enabled: enabled,
                running: runningTask == tasks[i],
                onTap: () => onRun(tasks[i]),
              ),
            ),
        ],
      ),
    );
  }
}

/// 每颗按钮的图标。
///
/// 【为什么不放在 AiTask 里】ai_task.dart 是纯 Dart 的 domain 文件，掺进
/// IconData 就等于让领域层依赖 material。图标是呈现层的选择，将来换一套
/// 图标不该动到任务定义。
IconData _iconOf(AiTask task) {
  switch (task) {
    case AiTask.analyzeBill:
      return Icons.insights_rounded;
    case AiTask.findIssues:
      return Icons.rule_rounded;
    case AiTask.saveTips:
      return Icons.savings_outlined;
    case AiTask.trend:
      return Icons.show_chart_rounded;
  }
}

class _AiButton extends StatelessWidget {
  const _AiButton({
    required this.task,
    required this.enabled,
    required this.running,
    required this.onTap,
  });

  final AiTask task;
  final bool enabled;
  final bool running;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    // 关着的时候不置灰到不可读：它还是一颗能点的按钮，只是点了会告诉你
    // 去设置里开。灰到看不见的按钮等于不存在。
    final Color ink = enabled ? scheme.primary : scheme.onSurfaceVariant;

    return PressableScale(
      scale: AppTheme.pressScaleSmall,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey<String>('ai-action-' + task.id),
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
          onTap: running ? null : onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 14, 8),
            decoration: AppTheme.insetDecoration(
              scheme,
              radius: AppTheme.radiusPill,
              darkAlpha: 0.45,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                // 【为什么图标和转圈走 AnimatedSwitcher】直接换 Widget 会让
                // 这颗胶囊在点下去的那一帧横向抖 2dp：13px 的转圈和 15px 的
                // 图标宽度不同。叠一层 120ms 的交叉淡入，尺寸变化被淡化，
                // 眼睛读到的是「亮了一下」，而不是「按钮挪了一下」。
                SizedBox(
                  width: 15,
                  height: 15,
                  child: AnimatedSwitcher(
                    duration: AppTheme.motionFast,
                    switchInCurve: AppTheme.motionCurve,
                    switchOutCurve: AppTheme.motionCurveSoft,
                    child: running
                        ? SizedBox(
                            key: const ValueKey<String>('spin'),
                            width: 15,
                            height: 15,
                            child: Padding(
                              padding: const EdgeInsets.all(1),
                              child: CircularProgressIndicator(
                                strokeWidth: 1.6,
                                color: ink,
                              ),
                            ),
                          )
                        : Icon(
                            _iconOf(task),
                            key: const ValueKey<String>('icon'),
                            size: 15,
                            color: ink,
                          ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  task.label,
                  style: TextStyle(
                    fontSize: AppTheme.fontSizeLabel + 1,
                    height: 1.1,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

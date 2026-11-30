import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../domain/dashboard_rhythm.dart';
import '../providers/dashboard_providers.dart';

/// 连续记账卡：一个大数字 + 五个里程碑方块。
///
/// 【为什么要这块】记账 App 最难的不是记，是**第二天还想打开**。
/// 月度报表奖励的是「记了很多」，而连续天数奖励的是「今天记了」——
/// 前者要等到月底才看得见，后者现在就能看见。
///
/// 里程碑取 3 / 7 / 14 / 30 / 60：第一格三天就到手，让人相信这套东西
/// 是活的；后面几格是长期目标。已达成的实心，未达成的虚线框。
class StreakCard extends ConsumerWidget {
  const StreakCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextTheme typography = theme.textTheme;
    final AsyncValue<DashboardStreak> async =
        ref.watch(dashboardStreakProvider);
    final DashboardStreak streak = async.valueOrNull ?? DashboardStreak.empty;

    // 没有任何流水时不显示：一个「0 天」的大数字不是激励，是判决。
    if (async.hasValue && streak.days == 0 && streak.daysWithEntries.isEmpty) {
      return const SizedBox.shrink();
    }

    final int? next = streak.nextMilestone;

    return Container(
      key: const ValueKey<String>('dashboard-streak'),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: AppTheme.cardPadding,
      decoration: AppTheme.panelDecoration(scheme),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                '${streak.days}',
                key: const ValueKey<String>('streak-days'),
                style: typography.headlineMedium?.copyWith(
                  fontSize: 34,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.2,
                  height: 1.0,
                  color: streak.days > 0
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 6),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '天',
                  style: typography.labelLarge?.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  streak.days == 0 ? '今天记一笔就开始' : '连续记账',
                  style: typography.labelSmall?.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            next == null
                ? '所有里程碑都点亮了，这套账已经跟了你两个月以上。'
                : '再记 ${streak.toNextMilestone} 天到 $next 天。',
            key: const ValueKey<String>('streak-hint'),
            style: typography.bodySmall?.copyWith(
              fontSize: 12,
              height: 1.35,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              for (int i = 0; i < kStreakMilestones.length; i += 1)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: i == kStreakMilestones.length - 1 ? 0 : 6,
                    ),
                    child: _MilestoneTile(
                      index: i,
                      target: kStreakMilestones[i],
                      achieved: streak.days >= kStreakMilestones[i],
                      scheme: scheme,
                      typography: typography,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MilestoneTile extends StatelessWidget {
  const _MilestoneTile({
    required this.index,
    required this.target,
    required this.achieved,
    required this.scheme,
    required this.typography,
  });

  final int index;
  final int target;
  final bool achieved;
  final ColorScheme scheme;
  final TextTheme typography;

  @override
  Widget build(BuildContext context) {
    // 未达成用虚线框而不是浅灰实线：虚线读起来是「还空着，等你填」，
    // 浅灰实线读起来是「这块坏了」。
    return Container(
      key: ValueKey<String>('streak-milestone-$index'),
      height: 52,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        color: achieved
            ? scheme.primary.withValues(alpha: 0.16)
            : Colors.transparent,
        border: achieved
            ? Border.all(
                color: scheme.primary.withValues(alpha: 0.4),
                width: 0.5,
              )
            : null,
      ),
      child: CustomPaint(
        painter: achieved ? null : _DashedBorderPainter(scheme),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                achieved
                    ? Icons.local_fire_department_rounded
                    : Icons.local_fire_department_outlined,
                size: 16,
                color: achieved
                    ? scheme.primary
                    : scheme.onSurfaceVariant.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 2),
              Text(
                '$target',
                style: typography.labelSmall?.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: achieved
                      ? scheme.onSurface
                      : scheme.onSurfaceVariant.withValues(alpha: 0.6),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 圆角虚线边框。
///
/// Flutter 没有内置的虚线边框，用 Path 上的 dashPath 自己画 —— 比引入
/// 一个只为虚线服务的包划算。
class _DashedBorderPainter extends CustomPainter {
  _DashedBorderPainter(this.scheme);

  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = scheme.onSurfaceVariant.withValues(alpha: 0.35);
    final RRect rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(AppTheme.radiusField),
    );
    final Path source = Path()..addRRect(rrect);
    const double dash = 4;
    const double gap = 4;
    for (final PathMetric metric in source.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        canvas.drawPath(
          metric.extractPath(distance, distance + dash),
          paint,
        );
        distance += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter oldDelegate) =>
      oldDelegate.scheme != scheme;
}

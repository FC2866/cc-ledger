import 'package:flutter/material.dart';

import '../../../app/config/app_theme.dart';
import '../../../shared/widgets/donut_chart.dart';
import '../../../shared/widgets/money_text.dart';
import '../../../shared/widgets/sheen_sweep.dart';

/// 动效自检面板。
///
/// 【为什么要有这个东西】用户三次反馈「压根没有动效」。前两次的原因都
/// 出在**播放时机**而不是动效本身：一次是记账页盖住了首页（滚动在背后
/// 跑完），一次是冷启动时 Android 启动图还没退场。这类问题在开发机上
/// 看不出来，在用户手上就是「一次也没见过」。
///
/// 与其继续解释「它其实在跑」，不如给一个按钮：按下去，三条信息型动效
/// 当场重播一遍。看得见就是看得见，看不见就是真有问题 —— 这个面板把
/// 争论变成一次点击。
///
/// 【为什么放在设置页而不是首页】首页任何位置都要参与布局与滚动性能；
/// 这是诊断工具，不是功能，藏在设置里最合适。
Future<void> showMotionPreview(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext _) => const _MotionPreviewSheet(),
  );
}

class _MotionPreviewSheet extends StatefulWidget {
  const _MotionPreviewSheet();

  @override
  State<_MotionPreviewSheet> createState() => _MotionPreviewSheetState();
}

class _MotionPreviewSheetState extends State<_MotionPreviewSheet> {
  /// 每次按下「重播」加一，作为子组件的 key。
  ///
  /// 【为什么用 key 而不是改数值】金额滚动的状态机只在**首帧**和**数值
  /// 变化**时起跑；同一个 State 上再点一次不会有任何反应。换 key 等于
  /// 换一个全新的 State，它走进 fromZero 分支，从 0 重新数一遍。
  int _nonce = 0;

  static const int _demoCents = 128640;

  static const List<DonutSlice> _demoSlices = <DonutSlice>[
    DonutSlice(label: '餐饮', value: 6200, color: Color(0xFFFF9F0A), key: 'food'),
    DonutSlice(label: '交通', value: 2800, color: Color(0xFF0A84FF), key: 'ride'),
    DonutSlice(label: '购物', value: 1600, color: Color(0xFFBF5AF2), key: 'shop'),
  ];

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        child: Material(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(AppTheme.radiusDialog),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text('动效自检', style: theme.textTheme.titleLarge),
                const SizedBox(height: 6),
                Text(
                  '按「重播」应该看到三件事同时发生：金额从 0 数上来、'
                  '环图从空长满、卡片上有一道光扫过。少任何一件都说明'
                  '这一处没在跑。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                SheenSweep(
                  key: const ValueKey<String>('motion-demo-sheen'),
                  repeat: true,
                  travel: 0.66,
                  duration: AppTheme.motionSheenCycle,
                  alpha: 0.12,
                  widthFactor: 0.18,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(AppTheme.radiusField),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '资产结余 · 金额滚动 900ms',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 8),
                          MoneyText(
                            _demoCents,
                            key: ValueKey<String>(
                                'motion-demo-money-' + _nonce.toString()),
                            roll: true,
                            rollFromZero: true,
                            symbol: false,
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1.0,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '钱花在哪 · 环图生长 900ms',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: DonutChart(
                    key: ValueKey<String>(
                        'motion-demo-donut-' + _nonce.toString()),
                    slices: _demoSlices,
                    size: 168,
                    centerTop: '本月支出',
                    centerMain: '￥1,286.40',
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const ValueKey<String>('motion-demo-replay'),
                    onPressed: () => setState(() => _nonce++),
                    icon: const Icon(Icons.replay, size: AppTheme.iconSm),
                    label: const Text('重播'),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '按了「重播」还是什么都不动，就说明问题在渲染层，'
                  '与启动图、系统动画开关都无关 —— 把这一页截图发我就行。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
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

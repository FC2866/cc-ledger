import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';
import '../utils/motion.dart';

/// 骨架屏基元：一块圆角色块，可带一道缓慢扫过的光。
///
/// 【为什么不转圈】CircularProgressIndicator 只回答「在等」，骨架屏还回答
/// 「等的是什么形状」。复盘页的四块高度差很大（趋势 180、其余 96），
/// 转圈时整页会先跳一下再落定；骨架按真实高度占位，数据到了只换内容不换版式。
///
/// 【扫光是全项目唯一的循环动画】其余动效一律有限帧（见 EntryFade 的注释）。
/// 这里破例，因为它表达的是「还没完」，本来就该一直动到数据到达为止。
/// 代价是 pumpAndSettle 永远等不到静止 —— 所以：
///   1. [reduceMotion] 为真时控制器停下、停在半程（静态也能看出是占位）；
///   2. 测试里只 pump 固定时长，不调 pumpAndSettle；
///   3. 骨架只在数据未到时存在，数据到达即整块换掉，不会残留在页面上。
class SkeletonBox extends StatefulWidget {
  const SkeletonBox({
    super.key,
    this.width,
    this.height = 12,
    this.radius = 8,
  });

  final double? width;
  final double height;
  final double radius;

  /// 一次扫光的周期。1.2s 是「能看出在动，又不催人」的下限；
  /// 再快会像进度条，再慢会像卡住了。
  static const Duration shimmerPeriod = Duration(milliseconds: 1200);

  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _reduced = false;
  bool _synced = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: SkeletonBox.shimmerPeriod,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 系统的「减少动效」开关可能在运行中被改（无障碍设置页切回来），
    // 所以每次依赖变化都重新对一次，而不是只在 initState 判一次。
    final bool reduced = reduceMotion(context);
    if (_synced && reduced == _reduced) return;
    _synced = true;
    _reduced = reduced;
    if (reduced) {
      _controller.stop();
      // 停在 0.5：光正好扫到中间，静态下也是一块有渐变的占位，
      // 不会退化成一整片死灰色。
      _controller.value = 0.5;
    } else {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool dark = theme.brightness == Brightness.dark;
    final Color base = theme.colorScheme.surfaceContainerHigh;
    // 深色底上白光只要 0.10 就够（#23262F 之上一点就亮）；
    // 浅色底 #F1F3F8 本来就近白，得给到 0.85 才扫得出来。
    final Color sheen = Colors.white.withValues(alpha: dark ? 0.10 : 0.85);

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            ColoredBox(color: base),
            AnimatedBuilder(
              animation: _controller,
              builder: (BuildContext context, Widget? _) {
                // Align 的 x 从 -2.4 走到 2.4：光条宽 55%，两端各留一段
                // 完全在框外的行程，看起来是「扫过去」而不是「原地闪」。
                return Align(
                  alignment: Alignment(-2.4 + 4.8 * _controller.value, 0),
                  child: FractionallySizedBox(
                    widthFactor: 0.55,
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: <Color>[
                            sheen.withValues(alpha: 0),
                            sheen,
                            sheen.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// 一条文字占位。宽度用比例给（0.4 / 0.7），这样在 320 与 390 上都不会顶满。
class SkeletonLine extends StatelessWidget {
  const SkeletonLine({super.key, this.widthFactor = 0.7, this.height = 12});

  final double widthFactor;
  final double height;

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: widthFactor,
      child: SkeletonBox(height: height),
    );
  }
}

/// 首页流水列表的加载占位：三行「圆饼 + 两行字 + 金额」。
///
/// 行高 40 + 上下 padding 12 对齐 TransactionTile 的真实高度，
/// 数据到了不会整页往上跳。
class SkeletonListTile extends StatelessWidget {
  const SkeletonListTile({super.key, this.rows = 4});

  final int rows;

  @override
  Widget build(BuildContext context) {
    // 【为什么是 ListView 而不是 Column】首页把这块塞在 Expanded 里，
    // 320×480 的短屏给到的最大高度只有 182，而三行 × (40 + 上下 padding 24)
    // = 192 —— Column 会直接报 RenderFlex overflowed by 10.0 pixels。
    // 骨架屏溢出的代价比真内容更高：它出现在首帧，用户还没看到任何数据
    // 就先看到一屏黄黑条纹。ListView 在高度不够时自己裁掉最后一行，
    // 禁用滚动是因为这本来就是「马上要被替换掉」的占位，不该能拖。
    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      children: <Widget>[
        for (int i = 0; i < rows; i++)
          const Padding(
            padding: AppTheme.rowPadding,
            child: Row(
              children: <Widget>[
                SkeletonBox(width: 40, height: 40, radius: 20),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      SkeletonLine(widthFactor: 0.42, height: 13),
                      SizedBox(height: 6),
                      SkeletonLine(widthFactor: 0.66, height: 11),
                    ],
                  ),
                ),
                SizedBox(width: 8),
                SkeletonBox(width: 64, height: 14),
              ],
            ),
          ),
      ],
    );
  }
}

/// 趋势图的加载占位：六组柱子，高度按固定比例错落。
///
/// 用固定的假高度而不是随机：随机会在每帧重排时抖，且同一屏两次进入长得不一样。
class SkeletonChart extends StatelessWidget {
  const SkeletonChart({super.key, this.height = 180});

  final double height;

  static const List<double> _ratios = <double>[
    0.35,
    0.55,
    0.42,
    0.72,
    0.50,
    0.88,
  ];

  @override
  Widget build(BuildContext context) {
    // 柱区高度 = 总高 - 底部标签带 18 - 上下 padding，和 TrendChart 的算法一致。
    final double plot = (height - 18 - 20).clamp(40.0, height);
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            for (int i = 0; i < _ratios.length; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: SkeletonBox(
                    height: plot * _ratios[i],
                    radius: 4,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 「本月 vs 上月」卡的占位：三行「标签 + 金额 + 比率」。
class SkeletonCompareCard extends StatelessWidget {
  const SkeletonCompareCard({super.key, this.height = 96});

  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            for (int i = 0; i < 3; i++)
              const Row(
                children: <Widget>[
                  SkeletonBox(width: 28, height: 11),
                  SizedBox(width: 10),
                  SkeletonBox(width: 84, height: 13),
                  Spacer(),
                  SkeletonBox(width: 52, height: 11),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// 分类排行占位：三行「序号 + 名称 + 占比条」。
class SkeletonRanking extends StatelessWidget {
  const SkeletonRanking({super.key, this.height = 96, this.rows = 3});

  final double height;
  final int rows;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Column(
        children: <Widget>[
          for (int i = 0; i < rows; i++)
            Padding(
              // 最后一行不留那 10 的间距：三行 × (23 + 10) = 99 > 96，
              // 骨架屏自己溢出比真内容溢出更荒唐 —— 它出现在首帧，
              // 用户看到的第一个画面就是黄黑条纹。
              padding: EdgeInsets.only(bottom: i == rows - 1 ? 0 : 10),
              child: const Row(
                children: <Widget>[
                  SkeletonBox(width: 12, height: 11),
                  SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            SkeletonBox(width: 56, height: 12),
                            Spacer(),
                            SkeletonBox(width: 48, height: 12),
                          ],
                        ),
                        SizedBox(height: 5),
                        SkeletonBox(height: 6, radius: 3),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 逐月对比占位：两行整块卡片。
class SkeletonMonthGrid extends StatelessWidget {
  const SkeletonMonthGrid({super.key, this.height = 96, this.rows = 2});

  final double height;
  final int rows;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Column(
        children: <Widget>[
          for (int i = 0; i < rows; i++)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
              child: const Row(
                children: <Widget>[
                  SkeletonBox(width: 64, height: 13),
                  Spacer(),
                  SkeletonBox(width: 36, height: 11),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

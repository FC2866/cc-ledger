import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/shared/widgets/skeleton_box.dart';

/// 骨架屏（B3）的契约。
///
/// 它有两副面孔，必须都钉住：
/// 1. 正常情况 —— 扫光在动，这是全项目唯一的循环动画；
/// 2. 用户关了动效 —— 控制器停下、停在半程，静态也得像「占位」而不像「坏块」。
/// 因为扫光永不静止，这里**一律不调 pumpAndSettle**，只 pump 固定时长。
///
/// 【取尺寸别用 find.byWidget】骨架块大量是 const 实例，同一个 widget 对象
/// 会被多个 Element 复用，byWidget 会命中多条、getSize 直接抛 Too many elements。
/// 一律走 Element 的 renderObject。
void main() {
  Future<void> pumpSkeleton(
    WidgetTester tester,
    Widget child, {
    bool reduceMotion = false,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(390, 844),
            devicePixelRatio: 1,
            disableAnimations: reduceMotion,
          ),
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    );
  }

  List<Size> sizesOf(WidgetTester tester) {
    return find
        .byType(SkeletonBox)
        .evaluate()
        .map((Element e) => (e.renderObject! as RenderBox).size)
        .toList();
  }

  double sheenX(WidgetTester tester) {
    final Align align = tester.widget<Align>(
      find
          .descendant(
            of: find.byType(SkeletonBox).first,
            matching: find.byType(Align),
          )
          .first,
    );
    return (align.alignment as Alignment).x;
  }

  testWidgets('扫光会走：300ms 后光条位置变了', (WidgetTester tester) async {
    await pumpSkeleton(tester, const SkeletonBox(width: 120));
    final double start = sheenX(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(sheenX(tester), isNot(start));
  });

  testWidgets('减少动效时停在半程，且不再调度帧', (WidgetTester tester) async {
    await pumpSkeleton(
      tester,
      const SkeletonBox(width: 120),
      reduceMotion: true,
    );
    // -2.4 + 4.8 * 0.5 == 0：光正压在中间，静态下是一块有渐变的占位。
    expect(sheenX(tester), 0.0);
    await tester.pump(const Duration(milliseconds: 600));
    expect(sheenX(tester), 0.0, reason: '停了就不该再动');
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('尺寸与圆角照参数走，底色是中性的 surfaceContainerHigh',
      (WidgetTester tester) async {
    await pumpSkeleton(
      tester,
      const SkeletonBox(width: 40, height: 40, radius: 20),
    );

    final Finder box = find.byType(SkeletonBox);
    expect(tester.getSize(box), const Size(40, 40));
    final ClipRRect clip = tester.widget<ClipRRect>(
      find.descendant(of: box, matching: find.byType(ClipRRect)),
    );
    expect((clip.borderRadius as BorderRadius).topLeft.x, 20);
    final ColoredBox fill = tester.widget<ColoredBox>(
      find.descendant(of: box, matching: find.byType(ColoredBox)).first,
    );
    expect(fill.color, AppTheme.dark.colorScheme.surfaceContainerHigh);
  });

  testWidgets('SkeletonListTile 按 rows 铺行，每行一个圆饼', (WidgetTester tester) async {
    await pumpSkeleton(
      tester,
      const SizedBox(height: 400, child: SkeletonListTile(rows: 3)),
    );
    final List<Size> squares =
        sizesOf(tester).where((Size s) => s == const Size(40, 40)).toList();
    expect(squares.length, 3);
  });

  testWidgets('SkeletonChart 画 6 根柱，总高照参数', (WidgetTester tester) async {
    await pumpSkeleton(tester, const SkeletonChart(height: 180));
    expect(tester.getSize(find.byType(SkeletonChart)).height, 180);
    expect(find.byType(SkeletonBox), findsNWidgets(6));
  });

  testWidgets('三块结构骨架各自的尺寸与行数', (WidgetTester tester) async {
    await pumpSkeleton(
      tester,
      const Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SkeletonCompareCard(height: 96),
          SkeletonRanking(height: 96, rows: 3),
          SkeletonMonthGrid(height: 96, rows: 2),
        ],
      ),
    );
    expect(tester.getSize(find.byType(SkeletonCompareCard)).height, 96);
    expect(tester.getSize(find.byType(SkeletonRanking)).height, 96);
    expect(tester.getSize(find.byType(SkeletonMonthGrid)).height, 96);
    // 排行每行一条 6 高的占比条。
    final List<Size> bars =
        sizesOf(tester).where((Size s) => s.height == 6).toList();
    expect(bars.length, 3);
    expect(tester.takeException(), isNull, reason: '96 高里装 3 行不能溢出');
  });
}

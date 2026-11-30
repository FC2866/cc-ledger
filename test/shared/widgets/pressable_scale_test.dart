import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/shared/widgets/pressable_scale.dart';

/// 按压反馈的契约。
///
/// 这个组件是「旁听」而不是「接管」：它不能抢走子组件的手势，
/// 否则列表里的 InkWell 就点不动了。所以除了缩放本身，这里还要守住
/// 「点得动」「空白区域也按得出反馈」「松手回弹」三件事。
void main() {
  Future<void> pumpScale(WidgetTester tester, Widget child) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: Center(child: child)),
      ),
    );
  }

  double scaleOf(WidgetTester tester) {
    return tester
        .widget<AnimatedScale>(
          find.descendant(
            of: find.byType(PressableScale),
            matching: find.byType(AnimatedScale),
          ),
        )
        .scale;
  }

  testWidgets('按下缩到 scale，松手回到 1', (WidgetTester tester) async {
    await pumpScale(
      tester,
      const PressableScale(
        scale: 0.9,
        child: SizedBox(
          key: ValueKey<String>('box'),
          width: 100,
          height: 100,
        ),
      ),
    );
    expect(scaleOf(tester), 1.0);

    final TestGesture gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey<String>('box'))),
    );
    await tester.pump();
    expect(scaleOf(tester), 0.9);

    await gesture.up();
    await tester.pump();
    expect(scaleOf(tester), 1.0);
  });

  testWidgets('不抢子组件的点击：里面的 InkWell 照常拿到 onTap', (WidgetTester tester) async {
    int taps = 0;
    await pumpScale(
      tester,
      PressableScale(
        child: InkWell(
          key: const ValueKey<String>('tap'),
          onTap: () => taps++,
          child: const SizedBox(width: 100, height: 100),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey<String>('tap')));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('enabled: false 时按下也不缩', (WidgetTester tester) async {
    await pumpScale(
      tester,
      const PressableScale(
        scale: 0.9,
        enabled: false,
        child: SizedBox(
          key: ValueKey<String>('box'),
          width: 100,
          height: 100,
        ),
      ),
    );

    final TestGesture gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey<String>('box'))),
    );
    await tester.pump();
    expect(scaleOf(tester), 1.0);
    await gesture.up();
    await tester.pump();
  });

  // 【减少动效】系统开了「移除动画」时，缩放不是「变快」而是「不出现」。
  // 缩放是纯装饰：它不传递任何状态，关掉之后点击结果一模一样。
  // 别把它做成 Duration.zero 的闪一下 —— 那一帧仍然是一次视觉抖动。
  testWidgets('开了减少动效，按下不形变', (WidgetTester tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(400, 800),
          devicePixelRatio: 1.0,
          disableAnimations: true,
        ),
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(
            body: Center(
              child: PressableScale(
                scale: 0.9,
                child: SizedBox(
                  key: ValueKey<String>('box'),
                  width: 100,
                  height: 100,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final TestGesture gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey<String>('box'))),
    );
    await tester.pump();
    expect(scaleOf(tester), 1.0);
    await gesture.up();
    await tester.pump();
  });
}

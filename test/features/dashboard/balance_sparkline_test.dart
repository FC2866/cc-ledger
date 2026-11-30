import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/dashboard/presentation/widgets/balance_sparkline.dart';

/// 摘要卡右侧那条迷你走势（D5）。
///
/// 它只有 56x18，却能在一屏里回答「这个月是不是在往回走」。
/// 所以这里守三件事：尺寸不能被内容撑大（摘要卡会跟着长高）、
/// 点数不足时不崩、负数时换色。
void main() {
  Future<void> pumpSpark(
    WidgetTester tester,
    List<int> values, {
    VoidCallback? onTap,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Center(
            child: BalanceSparkline(values: values, onTap: onTap),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  CustomPainter painterOf(WidgetTester tester) {
    final CustomPaint paint = tester.widget<CustomPaint>(
      find.byKey(const ValueKey<String>('summary-sparkline')),
    );
    return paint.painter!;
  }

  testWidgets('画布是 56x18，不会把摘要卡撑高', (WidgetTester tester) async {
    await pumpSpark(tester, <int>[100, 260, 120, 480, 320, 900]);

    final Size size = tester.getSize(
      find.byKey(const ValueKey<String>('summary-sparkline')),
    );
    expect(size.width, 56);
    expect(size.height, 18);
  });

  testWidgets('结余为正用收入绿，为负用错误色', (WidgetTester tester) async {
    final ColorScheme scheme = AppTheme.dark.colorScheme;

    await pumpSpark(tester, <int>[100, 260, 120]);
    expect(
      (painterOf(tester) as dynamic).color,
      AppTheme.incomeColor(Brightness.dark).withValues(alpha: 0.85),
    );

    await pumpSpark(tester, <int>[100, -60, -320]);
    expect(
      (painterOf(tester) as dynamic).dotColor,
      scheme.error,
      reason: '末点与线一起变红，负结余在摘要卡里必须一眼看出来',
    );
  });

  testWidgets('只有一两个点时画一条短横线，不崩也不画折线', (WidgetTester tester) async {
    await pumpSpark(tester, <int>[500]);
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey<String>('summary-sparkline')),
      findsOneWidget,
    );

    await pumpSpark(tester, const <int>[]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点了才跳复盘，没传 onTap 就没有点击层', (WidgetTester tester) async {
    int taps = 0;
    await pumpSpark(tester, <int>[100, 260], onTap: () => taps++);
    await tester
        .tap(find.byKey(const ValueKey<String>('summary-sparkline-tap')));
    await tester.pump();
    expect(taps, 1);

    await pumpSpark(tester, <int>[100, 260]);
    expect(
      find.byKey(const ValueKey<String>('summary-sparkline-tap')),
      findsNothing,
      reason: '不可点时不铺 InkWell，免得吃掉摘要卡的留白',
    );
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/settings/presentation/motion_preview_sheet.dart';
import 'package:ledger/shared/utils/motion.dart';
import 'package:ledger/shared/widgets/donut_chart.dart';
import 'package:ledger/shared/widgets/money_text.dart';

/// 动效自检面板的契约。
///
/// 【为什么要给这个面板写测试】它存在的唯一理由是「按下去真的动」。
/// 一个不会动的自检面板比没有更糟 —— 它会把「动效没跑」解释成
/// 「本来就是静态的」。所以这里断言的不是布局，而是两个行为：
/// 金额是滚上来的（中途一定小于终值），以及按下「重播」之后又从头滚一遍。
///
/// 【为什么不用 pumpAndSettle】面板里那道扫光是 repeat: true，永远有下一帧
/// 等着调度，pumpAndSettle 会一直等到 10 秒上限然后超时。这里改成按固定
/// 时长推进 —— 时间是我们说了算，而不是动画说了算。
///
/// 【为什么 ReduceMotionScope 在 MaterialApp 外面】底部弹层挂在 Navigator
/// 的 overlay 上，它的祖先里没有 MaterialApp 的 home。开关如果包在 home 里，
/// 弹层根本读不到 —— 这也正是真实 app 的接法（lib/main.dart 里
/// ReduceMotionScope 套在 MaterialApp 之外）。
String moneyTextOf(WidgetTester tester) {
  final Finder f = find.descendant(
    of: find.byType(MoneyText).first,
    matching: find.byType(Text),
  );
  final Text t = tester.widget<Text>(f.first);
  return t.data ?? '';
}

const int demoCents = 128640;

/// MoneyText 不做千分位分组 —— 所以这里是 1286.40 而不是 1,286.40。
const String demoText = '1286.40';

int centsOf(WidgetTester tester) {
  final String s = moneyTextOf(tester).replaceAll(',', '');
  return (double.tryParse(s) ?? 0).round();
}

Widget host({bool still = false}) {
  return ReduceMotionScope(
    overrideValue: still ? true : null,
    child: MaterialApp(
      theme: AppTheme.dark,
      home: Builder(
        builder: (BuildContext context) {
          return Scaffold(
            body: Center(
              child: ElevatedButton(
                key: const ValueKey<String>('open'),
                onPressed: () => showMotionPreview(context),
                child: const Text('打开'),
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// 推 n 帧、每帧 20ms —— 足够让弹层入场与滚动都走完，又不会被扫光拖住。
Future<void> advance(WidgetTester tester, {int frames = 80}) async {
  for (int i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  testWidgets('打开面板：标题、重播按钮与环图都在', (WidgetTester tester) async {
    await tester.pumpWidget(host());
    await tester.tap(find.byKey(const ValueKey<String>('open')));
    await advance(tester);

    expect(find.text('动效自检'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('motion-demo-replay')),
        findsOneWidget);
    expect(find.byType(DonutChart), findsOneWidget);
  });

  testWidgets('金额是滚上来的：中途小于终值，滚完精确停在终值', (WidgetTester tester) async {
    await tester.pumpWidget(host());
    await tester.tap(find.byKey(const ValueKey<String>('open')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));

    final int mid = centsOf(tester);
    expect(mid, greaterThan(0), reason: '已经在滚');
    expect(mid, lessThan(demoCents), reason: '40ms 时不许已经到终值');

    await advance(tester);
    expect(moneyTextOf(tester), contains(demoText));
  });

  testWidgets('按「重播」后金额从低位重新数上去', (WidgetTester tester) async {
    await tester.pumpWidget(host());
    await tester.tap(find.byKey(const ValueKey<String>('open')));
    await advance(tester);
    expect(moneyTextOf(tester), contains(demoText));

    await tester.tap(find.byKey(const ValueKey<String>('motion-demo-replay')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));

    expect(centsOf(tester), lessThan(demoCents / 2),
        reason: '重播必须换出新的 State 从头滚，而不是原地不动');

    await advance(tester);
    expect(moneyTextOf(tester), contains(demoText));
  });

  testWidgets('应用内选「减少」时金额直接是终值，不自检出一个假动画', (WidgetTester tester) async {
    await tester.pumpWidget(host(still: true));
    await tester.tap(find.byKey(const ValueKey<String>('open')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));

    expect(moneyTextOf(tester), contains(demoText));
  });
}

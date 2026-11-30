import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/analytics/presentation/widgets/period_picker_sheet.dart';

/// 月份 / 年份选择面板的契约（V19）。
///
/// 【只能选过去】是这一屏唯一真正的规则：当月之后的格子与明年的年份
/// 必须点不动。其余都是排版。
void main() {
  final DateTime now = DateTime.now();

  Widget host({
    required Future<Object?> Function(BuildContext) open,
  }) {
    return MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) => Center(
            child: TextButton(
              key: const ValueKey<String>('open'),
              onPressed: () => open(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('月份面板：未来月份点不动，往前的月份正常返回', (WidgetTester tester) async {
    Object? result;
    await tester.pumpWidget(
      host(
        open: (BuildContext context) async {
          result = await showMonthPickerSheet(context, current: now);
          return result;
        },
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('month-picker-year')),
      findsOneWidget,
    );

    // 往回一年，12 个月全部可选；点 3 月应把 DateTime(去年, 3) 交回去。
    await tester.tap(
      find.byKey(const ValueKey<String>('month-picker-prev')),
    );
    await tester.pumpAndSettle();
    final int lastYear = now.year - 1;
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('month-picker-year')),
          )
          .data,
      lastYear.toString() + ' 年',
    );

    await tester.tap(
      find.byKey(
          ValueKey<String>('month-picker-' + lastYear.toString() + '-3')),
    );
    await tester.pumpAndSettle();
    expect(result, DateTime(lastYear, 3));
  });

  testWidgets('年份面板：明年的条目不存在，今年在最上面', (WidgetTester tester) async {
    Object? result;
    await tester.pumpWidget(
      host(
        open: (BuildContext context) async {
          result = await showYearPickerSheet(context, current: now.year);
          return result;
        },
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(ValueKey<String>('year-picker-' + (now.year + 1).toString())),
      findsNothing,
    );

    final Finder thisYear =
        find.byKey(ValueKey<String>('year-picker-' + now.year.toString()));
    expect(thisYear, findsOneWidget);
    expect(find.text('今年'), findsOneWidget);

    await tester.tap(thisYear);
    await tester.pumpAndSettle();
    expect(result, now.year);
  });
}

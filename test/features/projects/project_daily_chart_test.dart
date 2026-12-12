import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/projects/domain/project_calculator.dart';
import 'package:ledger/features/projects/presentation/widgets/project_daily_chart.dart';

/// 日维度双柱图（D3）的绘制契约。
///
/// painter 是私有类，这里不碰它的类型 —— 从 CustomPaint 上取实例后按字段读，
/// 和 trend_chart_test 读 progress 是同一套办法。它守的不是像素，而是
/// 「今天有没有被标出来」「空的那天有没有留在画布里」这两件事：
/// 它们一旦丢，图上就会变成一根分不清昨天的柱子。
void main() {
  const double height = 150;

  ProjectDailyPoint point(int dayStartMs, {int income = 0, int expense = 0}) {
    return ProjectDailyPoint(
      dayStartMs: dayStartMs,
      incomeCents: income,
      expenseCents: expense,
    );
  }

  int dayStart(DateTime day) {
    return DateTime(day.year, day.month, day.day).millisecondsSinceEpoch;
  }

  Future<void> pumpChart(
    WidgetTester tester,
    List<ProjectDailyPoint> points, {
    DateTime? today,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: ProjectDailyChart(
              points: points,
              height: height,
              today: today,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  CustomPainter painterOf(WidgetTester tester) {
    final CustomPaint paint = tester.widget<CustomPaint>(
      find.byKey(const ValueKey<String>('project-daily-chart-canvas')),
    );
    return paint.painter!;
  }

  testWidgets('今天那一槽带 todayStartMs 与主色，画布才知道标哪根', (WidgetTester tester) async {
    final DateTime today = DateTime(2026, 11, 29);
    await pumpChart(
      tester,
      <ProjectDailyPoint>[
        point(dayStart(today), expense: 12000),
        point(dayStart(today.subtract(const Duration(days: 1))), expense: 3000),
      ],
      today: today,
    );

    final dynamic painter = painterOf(tester);
    expect(painter.todayStartMs, dayStart(today));
    expect(
      painter.todayColor,
      AppTheme.dark.colorScheme.primary,
      reason: '今天用主色标，和收入的绿、支出的红都区分得开',
    );
  });

  testWidgets('不传 today 时按本机今天算，取的是本地零点不是 UTC', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    final int todayStart =
        DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;

    await pumpChart(
        tester, <ProjectDailyPoint>[point(todayStart, expense: 500)]);

    expect((painterOf(tester) as dynamic).todayStartMs, todayStart);

    // 这条断言必须和 runner 的时区无关：CI 跑在 UTC 上，UTC 里"本地零点"就是 0 点，
    // 直接断言 % millisecondsPerDay != 0 会在 GitHub Actions 上必红。
    // 真正要守住的是"取的是本地零点、且落在今天这一格里"：
    //   1) 不晚于此刻（没取到未来）
    //   2) 距今不到一天（没取到昨天或更早）
    //   3) 恰好是本地零点（DateTime(y, m, d) 构造、非 UTC 构造）
    expect(todayStart, lessThanOrEqualTo(now.millisecondsSinceEpoch));
    expect(
      now.millisecondsSinceEpoch - todayStart,
      lessThan(const Duration(days: 1).inMilliseconds),
      reason: '本地零点不可能比此刻早一天以上',
    );
    expect(
      DateTime.fromMillisecondsSinceEpoch(todayStart).isUtc,
      isFalse,
      reason: '用本地构造，取到的是本地零点而不是 UTC 零点',
    );
    // 只在东八区这类有偏移的机器上顺带证一次"没走 UTC 口径"，UTC 机器上跳过即可。
    if (now.timeZoneOffset != Duration.zero) {
      expect(
        todayStart % Duration.millisecondsPerDay,
        isNot(0),
        reason: '本地零点在 UTC 下不是 0 点，能证明没用 UTC 口径',
      );
    }
  });

  testWidgets('没花钱的那天留在 points 里，才画得出零值底线', (WidgetTester tester) async {
    final DateTime today = DateTime(2026, 11, 29);
    await pumpChart(
      tester,
      <ProjectDailyPoint>[
        point(dayStart(today.subtract(const Duration(days: 2))), expense: 8000),
        point(dayStart(today.subtract(const Duration(days: 1))),
            expense: 0, income: 0),
        point(dayStart(today), expense: 2000),
      ],
      today: today,
    );

    final dynamic painter = painterOf(tester);
    final List<ProjectDailyPoint> points =
        painter.points as List<ProjectDailyPoint>;
    expect(points.length, 3);
    expect(
      points.where((ProjectDailyPoint p) => p.isEmpty).length,
      1,
      reason: '空天不能被过滤掉：它在画布上是那条 2px 底线',
    );
  });

  testWidgets('柱子从基线长上来，收敛到 1 之后不再调度帧', (WidgetTester tester) async {
    final DateTime today = DateTime(2026, 11, 29);
    final List<ProjectDailyPoint> points = <ProjectDailyPoint>[
      point(dayStart(today), expense: 12000),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child:
                ProjectDailyChart(points: points, height: height, today: today),
          ),
        ),
      ),
    );

    expect(
      tester.binding.hasScheduledFrame,
      isTrue,
      reason: '首帧动画已经在跑',
    );

    await tester.pump(const Duration(milliseconds: 120));
    final double mid = (painterOf(tester) as dynamic).progress as double;
    expect(mid, greaterThan(0.0));
    expect(mid, lessThan(1.0));

    await tester.pumpAndSettle();
    expect((painterOf(tester) as dynamic).progress, 1.0);
    expect(
      tester.binding.hasScheduledFrame,
      isFalse,
      reason: '有限帧：截图脚本与 pumpAndSettle 都不能被它挂住',
    );
  });

  testWidgets('全空的窗口走空态，不画画布', (WidgetTester tester) async {
    await pumpChart(
      tester,
      <ProjectDailyPoint>[
        point(dayStart(DateTime(2026, 11, 28))),
        point(dayStart(DateTime(2026, 11, 29))),
      ],
      today: DateTime(2026, 11, 29),
    );

    expect(
      find.byKey(const ValueKey<String>('project-daily-chart-canvas')),
      findsNothing,
    );
    expect(find.text('最近两周还没有流水'), findsOneWidget);
  });
}

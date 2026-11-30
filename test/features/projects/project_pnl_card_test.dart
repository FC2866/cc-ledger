import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/domain/project_calculator.dart';
import 'package:ledger/features/projects/presentation/widgets/project_daily_chart.dart';
import 'package:ledger/features/projects/presentation/widgets/project_pnl_card.dart';

/// 盈亏卡的三分支（指令 23 一②）。
///
/// 判定顺序是这张卡最容易写错的地方：
/// 1. 口径不显示进度条（cumulative / mixed）时，**先**走日维度块 ——
///    哪怕它已经「回本」，也不挂勋章（那是本金收回，不是持续投入项目该说的话）；
/// 2. fixed 口径才在「已回本 / 未回本」之间二选一。
///
/// 卡片本身是纯展示组件，不查库，所以这里直接喂 ProjectMetrics。
ProjectMetrics _metrics({
  BreakEvenBasis basis = BreakEvenBasis.fixed,
  int incomeCents = 0,
  int expenseCents = 0,
  int initialInvestmentCents = 50000,
  List<ProjectDailyPoint> dailyPoints = const <ProjectDailyPoint>[],
  int todayStartMs = 0,
}) {
  return ProjectMetrics(
    projectId: 'p1',
    incomeCents: incomeCents,
    expenseCents: expenseCents,
    initialInvestmentCents: initialInvestmentCents,
    breakEvenBasis: basis,
    dailyPoints: dailyPoints,
    todayStartMs: todayStartMs,
  );
}

ProjectDailyPoint _point({
  required int dayStartMs,
  int incomeCents = 0,
  int expenseCents = 0,
}) {
  return ProjectDailyPoint(
    dayStartMs: dayStartMs,
    incomeCents: incomeCents,
    expenseCents: expenseCents,
  );
}

Widget _wrap(ProjectMetrics metrics) {
  return MaterialApp(
    theme: AppTheme.dark,
    home: Scaffold(
      body: SingleChildScrollView(child: ProjectPnlCard(metrics: metrics)),
    ),
  );
}

void main() {
  group('fixed 口径', () {
    testWidgets('未回本给进度条与还差多少，不给勋章', (WidgetTester tester) async {
      await tester.pumpWidget(
        _wrap(_metrics(incomeCents: 20000, expenseCents: 5000)),
      );

      expect(
        find.byKey(const ValueKey<String>('project-pnl-progress')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey<String>('project-pnl-gap')),
          findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('project-pnl-medal')),
        findsNothing,
      );
      expect(find.byType(ProjectDailySummary), findsNothing);
      // 这一格在 fixed 口径下叫「初始投入」。
      expect(find.text('初始投入'), findsOneWidget);
      expect(find.text('回本线'), findsNothing);
    });

    testWidgets('已回本换勋章 + ROI + 纯利润，进度条消失', (WidgetTester tester) async {
      await tester.pumpWidget(
        _wrap(_metrics(incomeCents: 120000, expenseCents: 20000)),
      );

      expect(
        find.byKey(const ValueKey<String>('project-pnl-medal')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey<String>('project-pnl-roi')),
          findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('project-pnl-surplus')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('project-pnl-progress')),
        findsNothing,
      );
      expect(find.byType(ProjectDailySummary), findsNothing);
    });
  });

  group('cumulative / mixed 口径', () {
    for (final BreakEvenBasis basis in <BreakEvenBasis>[
      BreakEvenBasis.cumulative,
      BreakEvenBasis.mixed,
    ]) {
      testWidgets('$basis 口径不给进度条，改给日维度看板', (WidgetTester tester) async {
        await tester.pumpWidget(
          _wrap(
            _metrics(
              basis: basis,
              incomeCents: 80000,
              expenseCents: 30000,
              dailyPoints: <ProjectDailyPoint>[
                _point(dayStartMs: 0, expenseCents: 30000),
              ],
              todayStartMs: 0,
            ),
          ),
        );

        expect(
          find.byKey(const ValueKey<String>('project-pnl-progress')),
          findsNothing,
          reason: '累计支出每天在涨，进度条只会贴在 0 附近',
        );
        expect(find.byType(ProjectDailySummary), findsOneWidget);
        expect(find.text('每日投入 vs 收入'), findsOneWidget);
        expect(find.text('今日投入'), findsOneWidget);
        expect(find.text('今日收入'), findsOneWidget);
        expect(find.text('当日净额'), findsOneWidget);
        expect(find.text('累计净额'), findsOneWidget);
        // 这一格在非 fixed 口径下改叫「回本线」—— 钱是边干边花的，
        // 再叫「初始投入」会让人以为开工当天付过一笔。
        expect(find.text('回本线'), findsOneWidget);
        expect(find.text('初始投入'), findsNothing);
      });
    }

    testWidgets('持续投入口径即使已回本也不挂勋章', (WidgetTester tester) async {
      await tester.pumpWidget(
        _wrap(
          _metrics(
            basis: BreakEvenBasis.cumulative,
            incomeCents: 200000,
            expenseCents: 30000,
            dailyPoints: <ProjectDailyPoint>[
              _point(dayStartMs: 0, incomeCents: 200000, expenseCents: 30000),
            ],
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey<String>('project-pnl-medal')),
        findsNothing,
        reason: '口径判断必须排在 earned 之前',
      );
      expect(find.byType(ProjectDailySummary), findsOneWidget);
    });

    testWidgets('卡片上写明当前口径的提示，避免用户以为漏做了进度条', (WidgetTester tester) async {
      await tester.pumpWidget(
        _wrap(_metrics(basis: BreakEvenBasis.mixed)),
      );

      expect(find.text(BreakEvenBasis.mixed.hint), findsOneWidget);
    });
  });

  group('日维度看板', () {
    testWidgets('没有日数据时画空态，不画 canvas', (WidgetTester tester) async {
      await tester.pumpWidget(
        _wrap(_metrics(basis: BreakEvenBasis.cumulative)),
      );

      expect(find.text('最近两周还没有流水'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('project-daily-chart-canvas')),
        findsNothing,
      );
    });

    testWidgets('有日数据时画 canvas 并给出近 N 天', (WidgetTester tester) async {
      final List<ProjectDailyPoint> points = <ProjectDailyPoint>[
        for (int i = 0; i < ProjectCalculator.dailyWindow; i++)
          _point(dayStartMs: i * 86400000, expenseCents: 1000 * (i + 1)),
      ];
      await tester.pumpWidget(
        _wrap(
          _metrics(
            basis: BreakEvenBasis.cumulative,
            dailyPoints: points,
            todayStartMs: points.last.dayStartMs,
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey<String>('project-daily-chart-canvas')),
        findsOneWidget,
      );
      expect(find.text('近 14 天'), findsOneWidget);
      expect(find.text('最近两周还没有流水'), findsNothing);
    });

    testWidgets('今日投入 / 今日收入取当天那一格，不是累计', (WidgetTester tester) async {
      final int today = DateTime(2026, 11, 29).millisecondsSinceEpoch;
      await tester.pumpWidget(
        _wrap(
          _metrics(
            basis: BreakEvenBasis.cumulative,
            incomeCents: 999900,
            expenseCents: 888800,
            dailyPoints: <ProjectDailyPoint>[
              _point(
                dayStartMs: today - 86400000,
                incomeCents: 100000,
                expenseCents: 100000,
              ),
              _point(
                  dayStartMs: today, incomeCents: 86000, expenseCents: 42000),
            ],
            todayStartMs: today,
          ),
        ),
      );

      // 金额 key 挂在内部 Text 上（MoneyText.textKey），读渲染后的文本即可。
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('project-today-expense')),
            )
            .data,
        '￥420.00',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('project-today-income')),
            )
            .data,
        '￥860.00',
      );
      // 当日净额 +￥440.00，累计净额 +￥1111.00（9999 - 8888）。
      expect(find.text('+￥440.00'), findsOneWidget);
      expect(find.text('+￥1111.00'), findsOneWidget);
    });
  });
}

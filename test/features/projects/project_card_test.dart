import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/domain/project_calculator.dart';
import 'package:ledger/features/projects/presentation/widgets/project_card.dart';

/// ProjectCard 的展示契约（主文档 6.2）。
///
/// 卡片是纯展示组件，所以这里不需要 Riverpod、不需要数据库：
/// 只要喂一个 ProjectMetrics，就能断言它画出了什么字、进度条是什么颜色。
void main() {
  const ProjectModel stall = ProjectModel(
    id: 'p-stall',
    name: '市集摆摊',
    initialInvestmentCents: 50000,
    createdAt: 1000,
  );

  ProjectMetrics metrics({
    int income = 0,
    int expense = 0,
    int investment = 50000,
  }) {
    return ProjectMetrics(
      projectId: stall.id,
      incomeCents: income,
      expenseCents: expense,
      initialInvestmentCents: investment,
    );
  }

  Future<void> pumpCard(WidgetTester tester, ProjectMetrics m) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
              children: <Widget>[ProjectCard(project: stall, metrics: m)]),
        ),
      ),
    );
  }

  group('未回本', () {
    testWidgets('显示项目名、初始投入与进度百分比', (WidgetTester tester) async {
      await pumpCard(tester, metrics(income: 20000, expense: 5000));

      expect(find.text('市集摆摊'), findsOneWidget);
      expect(find.text('初始投入'), findsOneWidget);
      // N = 200-50 = 150 元，投入 500 元 -> 30.0%
      expect(find.text('回本进度 30.0%'), findsOneWidget);
      expect(find.text('进行中'), findsOneWidget);
      expect(find.text('已回本'), findsNothing);
    });

    testWidgets('显示还差多少回本，且进度条不是满值', (WidgetTester tester) async {
      await pumpCard(tester, metrics(income: 20000, expense: 5000));

      // 500 - 150 = 350 元
      expect(find.text('还差 ￥350.00'), findsOneWidget);

      final LinearProgressIndicator bar =
          tester.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey<String>('project-progress-p-stall')),
      );
      expect(bar.value, closeTo(0.3, 1e-9));
    });

    testWidgets('净收益为负时进度为 0，不出现负数进度', (WidgetTester tester) async {
      await pumpCard(tester, metrics(income: 0, expense: 8000));

      expect(find.text('回本进度 0.0%'), findsOneWidget);
      expect(find.text('还差 ￥580.00'), findsOneWidget);

      final LinearProgressIndicator bar =
          tester.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey<String>('project-progress-p-stall')),
      );
      expect(bar.value, 0.0);
    });

    testWidgets('不显示 ROI 行', (WidgetTester tester) async {
      await pumpCard(tester, metrics(income: 20000, expense: 5000));

      expect(find.textContaining('ROI'), findsNothing);
    });
  });

  group('已回本', () {
    testWidgets('显示已回本勋章、纯利润与 ROI', (WidgetTester tester) async {
      await pumpCard(tester, metrics(income: 80000, expense: 10000));

      // N = 700 元，投入 500 元 -> 纯利润 200 元，ROI 40%
      expect(find.text('已回本'), findsOneWidget);
      expect(find.text('进行中'), findsNothing);
      expect(find.text('纯利润 ￥200.00'), findsOneWidget);
      expect(find.text('ROI 40.0%（已回本）'), findsOneWidget);
      expect(find.text('回本进度 100%'), findsOneWidget);
    });

    testWidgets('刚好回本时纯利润为 0，进度满格', (WidgetTester tester) async {
      await pumpCard(tester, metrics(income: 50000));

      expect(find.text('纯利润 ￥0.00'), findsOneWidget);
      expect(find.text('ROI 0.0%（已回本）'), findsOneWidget);

      final LinearProgressIndicator bar =
          tester.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey<String>('project-progress-p-stall')),
      );
      expect(bar.value, 1.0);
    });
  });

  group('四个数字', () {
    testWidgets('初始投入/累计收入/累计支出/净收益全部呈现', (WidgetTester tester) async {
      await pumpCard(tester, metrics(income: 20000, expense: 5000));

      expect(find.text('累计收入'), findsOneWidget);
      expect(find.text('累计支出'), findsOneWidget);
      expect(find.text('净收益'), findsOneWidget);
      expect(find.text('￥200.00'), findsOneWidget);
      expect(find.text('￥50.00'), findsOneWidget);
      expect(find.text('￥150.00'), findsOneWidget);
    });
  });
}

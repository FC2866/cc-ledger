import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/presentation/providers/project_providers.dart';
import 'package:ledger/shared/widgets/project_chip_selector.dart';

/// 假的项目列表 Notifier。
///
/// 组件测试只验「拿到列表怎么画、点了回什么、新建走哪条路」，
/// 真实落库由 ProjectDao 自己的测试覆盖。用假 Notifier 还有两个副作用收益：
/// 1. 不碰 sqflite_ffi 的 isolate —— 它在 fakeAsync 下永远不会 resolve，
///    真接数据库的 widget 测试会卡到 pumpAndSettle 超时；
/// 2. 能直接断言「新建时传给 addProject 的模型长什么样」，比查库更直接。
class _FakeProjectNotifier extends ProjectListNotifier {
  _FakeProjectNotifier(this.seed);

  final List<ProjectModel> seed;

  /// 记录被 addProject 接收的项目。
  final List<ProjectModel> added = <ProjectModel>[];

  @override
  Future<List<ProjectModel>> build() async => seed;

  @override
  Future<void> addProject(ProjectModel project) async {
    added.add(project);
  }
}

void main() {
  const ProjectModel stall = ProjectModel(
    id: 'p-stall',
    name: '市集摆摊',
    initialInvestmentCents: 50000,
    createdAt: 1000,
  );

  const ProjectModel shop = ProjectModel(
    id: 'p-shop',
    name: '网店',
    initialInvestmentCents: 0,
    createdAt: 2000,
  );

  late _FakeProjectNotifier fake;

  /// 挂起选择器。返回后项目列表已经落地（build 的 Future 已 resolve）。
  Future<void> pumpSelector(
    WidgetTester tester, {
    List<ProjectModel> projects = const <ProjectModel>[],
    String? selectedProjectId,
    ValueChanged<ProjectModel?>? onSelected,
    bool allowCreate = true,
  }) async {
    fake = _FakeProjectNotifier(projects);
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          projectListNotifierProvider.overrideWith(() => fake),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ProjectChipSelector(
              selectedProjectId: selectedProjectId,
              onProjectSelected: onSelected ?? (_) {},
              allowCreate: allowCreate,
            ),
          ),
        ),
      ),
    );
    // 一次 pump 让 build() 的 Future 落地，第二次把新状态画出来。
    await tester.pump();
    await tester.pump();
  }

  /// 打开新建对话框。
  ///
  /// 刻意不用 pumpAndSettle：对话框里 autofocus 的 TextField 会一直闪光标，
  /// 每一帧都排下一帧，pumpAndSettle 会一路等到 10 分钟超时才报错。
  Future<void> openCreateDialog(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey<String>('project-chip-create')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('首项与项目列表', () {
    testWidgets('首项永远是「个人日常」', (WidgetTester tester) async {
      await pumpSelector(tester);

      expect(find.text(kPersonalChipLabel), findsOneWidget);
    });

    testWidgets('没有项目时只有个人日常 + 新建', (WidgetTester tester) async {
      await pumpSelector(tester);

      expect(find.text(kPersonalChipLabel), findsOneWidget);
      expect(find.text(kCreateProjectChipLabel), findsOneWidget);
      expect(find.byType(Text), findsNWidgets(2));
    });

    testWidgets('项目按传入顺序排在个人日常之后', (WidgetTester tester) async {
      await pumpSelector(tester, projects: const <ProjectModel>[shop, stall]);

      expect(find.text('网店'), findsOneWidget);
      expect(find.text('市集摆摊'), findsOneWidget);

      final double personalX =
          tester.getTopLeft(find.text(kPersonalChipLabel)).dx;
      final double shopX = tester.getTopLeft(find.text('网店')).dx;
      final double stallX = tester.getTopLeft(find.text('市集摆摊')).dx;
      expect(personalX < shopX, isTrue);
      expect(shopX < stallX, isTrue);
    });

    testWidgets('allowCreate=false 时不显示新建入口', (WidgetTester tester) async {
      await pumpSelector(tester,
          projects: const <ProjectModel>[stall], allowCreate: false);

      expect(find.text(kCreateProjectChipLabel), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('project-chip-create')),
        findsNothing,
      );
    });
  });

  group('选中态', () {
    testWidgets('selectedProjectId 为 null 时个人日常是选中项',
        (WidgetTester tester) async {
      await pumpSelector(tester, projects: const <ProjectModel>[stall]);

      final Finder personal =
          find.byKey(const ValueKey<String>('project-chip-personal'));
      expect(
        find.descendant(of: personal, matching: find.byIcon(Icons.check)),
        findsOneWidget,
      );
    });

    testWidgets('指定项目时该项目显示勾选，个人日常不是', (WidgetTester tester) async {
      await pumpSelector(
        tester,
        projects: const <ProjectModel>[stall, shop],
        selectedProjectId: 'p-stall',
      );

      final Finder stallChip =
          find.byKey(const ValueKey<String>('project-chip-p-stall'));
      final Finder personal =
          find.byKey(const ValueKey<String>('project-chip-personal'));
      expect(
        find.descendant(of: stallChip, matching: find.byIcon(Icons.check)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: personal, matching: find.byIcon(Icons.check)),
        findsNothing,
      );
    });
  });

  group('回调', () {
    testWidgets('点个人日常回调 null（project_id 落库为 NULL）',
        (WidgetTester tester) async {
      ProjectModel? picked = stall;
      bool called = false;
      await pumpSelector(
        tester,
        projects: const <ProjectModel>[stall],
        selectedProjectId: 'p-stall',
        onSelected: (ProjectModel? p) {
          called = true;
          picked = p;
        },
      );

      await tester
          .tap(find.byKey(const ValueKey<String>('project-chip-personal')));
      await tester.pump();

      expect(called, isTrue);
      expect(picked, isNull);
    });

    testWidgets('点项目回调对应模型', (WidgetTester tester) async {
      ProjectModel? picked;
      await pumpSelector(
        tester,
        projects: const <ProjectModel>[stall, shop],
        onSelected: (ProjectModel? p) => picked = p,
      );

      await tester
          .tap(find.byKey(const ValueKey<String>('project-chip-p-shop')));
      await tester.pump();

      expect(picked?.id, 'p-shop');
      expect(picked?.name, '网店');
    });
  });

  group('新建项目微型对话框', () {
    testWidgets('点新建弹出对话框，只有名字与初始投入两个输入', (WidgetTester tester) async {
      await pumpSelector(tester);
      await openCreateDialog(tester);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('new-project-name')),
          findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('new-project-investment')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        findsNWidgets(2),
      );
    });

    testWidgets('名称为空时提交被拦下，不落库', (WidgetTester tester) async {
      await pumpSelector(tester);
      await openCreateDialog(tester);

      await tester
          .tap(find.byKey(const ValueKey<String>('new-project-submit')));
      await tester.pump();

      expect(find.text('项目名不能为空'), findsOneWidget);
      expect(fake.added, isEmpty);
      // 对话框仍然开着，用户能补名字。
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('创建成功后交给 addProject、列表刷新、并立刻选中新项目',
        (WidgetTester tester) async {
      ProjectModel? selected;
      await pumpSelector(
        tester,
        onSelected: (ProjectModel? p) => selected = p,
      );
      await openCreateDialog(tester);

      await tester.enterText(
        find.byKey(const ValueKey<String>('new-project-name')),
        '夜市烤肠',
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('new-project-investment')),
        '120.5',
      );
      await tester
          .tap(find.byKey(const ValueKey<String>('new-project-submit')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(fake.added.length, 1);
      final ProjectModel created = fake.added.single;
      expect(created.name, '夜市烤肠');
      // 120.5 元 -> 12050 分，整数分不丢精度。
      expect(created.initialInvestmentCents, 12050);
      expect(created.isActive, isTrue);
      expect(created.id, isNotEmpty);

      // 新项目立刻被回调出去 —— 用户点新建的动机就是记到它头上。
      expect(selected?.name, '夜市烤肠');
      expect(selected?.id, created.id);
      // 对话框已关闭。
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('初始投入留空按 0 处理', (WidgetTester tester) async {
      await pumpSelector(tester);
      await openCreateDialog(tester);

      await tester.enterText(
        find.byKey(const ValueKey<String>('new-project-name')),
        '临时摊',
      );
      await tester
          .tap(find.byKey(const ValueKey<String>('new-project-submit')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(fake.added.single.initialInvestmentCents, 0);
    });

    testWidgets('取消不落库也不回调', (WidgetTester tester) async {
      bool called = false;
      await pumpSelector(
        tester,
        onSelected: (ProjectModel? p) => called = true,
      );
      await openCreateDialog(tester);

      await tester.enterText(
        find.byKey(const ValueKey<String>('new-project-name')),
        '不要了',
      );
      await tester.tap(find.text('取消'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(fake.added, isEmpty);
      expect(called, isFalse);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('初始投入填非法数字时被拦下', (WidgetTester tester) async {
      await pumpSelector(tester);
      await openCreateDialog(tester);

      await tester.enterText(
        find.byKey(const ValueKey<String>('new-project-name')),
        '非法投入',
      );
      // 输入框只放行数字与小数点，'-' 会被 formatter 吃掉，
      // 所以用 '1.2.3' 这种合法字符组成的非法数字验证兜底分支。
      await tester.enterText(
        find.byKey(const ValueKey<String>('new-project-investment')),
        '1.2.3',
      );
      await tester
          .tap(find.byKey(const ValueKey<String>('new-project-submit')));
      await tester.pump();

      expect(find.text('初始投入要填不小于 0 的数字'), findsOneWidget);
      expect(fake.added, isEmpty);
    });
  });
}

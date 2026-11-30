import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/presentation/create_project_dialog.dart';
import 'package:ledger/features/projects/presentation/providers/project_providers.dart';

class _FakeProjectNotifier extends ProjectListNotifier {
  final List<ProjectModel> added = <ProjectModel>[];

  @override
  Future<List<ProjectModel>> build() async => const <ProjectModel>[];

  @override
  Future<void> addProject(ProjectModel project) async {
    added.add(project);
  }
}

void main() {
  late _FakeProjectNotifier fake;
  String? result;

  Future<void> open(WidgetTester tester) async {
    fake = _FakeProjectNotifier();
    // 弹窗里现在有三张口径卡，每张都带一行解释，默认 800x600 的测试画布
    // 放不下：开关会被挤到可视区之外，tap 拿到的位置打不中它，
    // 于是「开关为 true」的断言读到 false。把画布调高，让整张弹窗进得来。
    tester.view.physicalSize = const Size(420, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          projectListNotifierProvider.overrideWith(() => fake),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => TextButton(
                onPressed: () async {
                  result = await CreateProjectDialog.show(context);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  setUp(() => result = null);

  testWidgets('名字为空时拦下，不落库', (WidgetTester tester) async {
    await open(tester);

    await tester.tap(find.byKey(const ValueKey<String>('project-save-button')));
    await tester.pump();

    expect(find.text('给项目起个名字'), findsOneWidget);
    expect(fake.added, isEmpty);
  });

  testWidgets('填名字与投入后创建并回传 id', (WidgetTester tester) async {
    await open(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('project-name-field')),
      '夜市摊位',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('project-investment-field')),
      '500',
    );
    await tester.tap(find.byKey(const ValueKey<String>('project-save-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(fake.added, hasLength(1));
    final ProjectModel created = fake.added.single;
    expect(created.name, '夜市摊位');
    expect(created.initialInvestmentCents, 50000);
    expect(created.status, ProjectStatus.active);
    expect(created.includeInGlobal, isFalse);
    expect(result, created.id);
  });

  testWidgets('初始投入留空按 0 处理', (WidgetTester tester) async {
    await open(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('project-name-field')),
      '纯副业',
    );
    await tester.tap(find.byKey(const ValueKey<String>('project-save-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(fake.added.single.initialInvestmentCents, 0);
  });

  testWidgets('打开「计入全局统计」后传给模型的开关为 true', (WidgetTester tester) async {
    await open(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('project-name-field')),
      '计入全局的项目',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('project-global-switch')),
    );
    await tester.pump();
    await tester
        .tap(find.byKey(const ValueKey<String>('project-global-switch')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('project-save-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(fake.added.single.includeInGlobal, isTrue);
  });

  testWidgets('取消不创建任何项目', (WidgetTester tester) async {
    await open(tester);

    await tester
        .tap(find.byKey(const ValueKey<String>('project-cancel-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(fake.added, isEmpty);
    expect(result, isNull);
  });
}

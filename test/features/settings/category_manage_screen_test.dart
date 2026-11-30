import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/settings/presentation/category_manage_screen.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/presentation/providers/category_providers.dart';
import 'package:ledger/shared/widgets/ledger_icons.dart';

/// 指令 21：分类管理页（改名 / 换图标 / 归档 / 删除）。
///
/// 归档是本轮新增的能力，也是最需要守住的一条：用户把「通讯」归档后，
/// 记账页不能再出现它，但历史流水必须仍然指着它 —— 所以归档是软删除，
/// 删掉的只是「可选项」这件事，不是数据。
///
/// 种子分类的 id 是运行时生成的 uuid，所以这里一律按名字反查 id，
/// 不在测试里硬编码 'cat-food' 这类假 id。

Future<void> _settle(WidgetTester tester, {int frames = 20}) async {
  for (int i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late CategoryDao categoryDao;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    categoryDao = CategoryDao(database: database);
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  /// 按名字取种子分类（id 是 uuid，只能查）。
  Future<CategoryModel> categoryNamed(String name) async {
    final List<CategoryModel> all = await categoryDao.getAll();
    return all.firstWhere((CategoryModel c) => c.name == name);
  }

  Future<void> pumpManage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const CategoryManageScreen(),
        ),
      ),
    );
    await _settle(tester);
  }

  // 分类网格里没有「···」按钮：点按 = 编辑，长按 = 底部操作层。
  // BottomSheet 的入场动画约 250ms，动画没跑完时整条路由是 IgnorePointer 的：
  // 在 120ms 就点选项会「点了个空」，弹层不收、回调不触发。
  Future<void> openActions(WidgetTester tester, String categoryId) async {
    await tester.longPress(
      find.byKey(ValueKey<String>('category-row-$categoryId')),
    );
    await _settle(tester, frames: 24);
  }

  Future<void> tapAction(WidgetTester tester, String label) async {
    await tester.tap(find.widgetWithText(ListTile, label));
    await _settle(tester, frames: 24);
  }

  /// 展开「已归档」区（默认收起）。
  Future<void> expandArchived(WidgetTester tester) async {
    await tester.tap(
      find.byKey(const ValueKey<String>('category-archived-header')),
    );
    await _settle(tester);
  }

  group('列表与分档', () {
    testWidgets('默认展示支出档，切到收入档能看到工资', (WidgetTester tester) async {
      final CategoryModel food = await categoryNamed('餐饮');
      final CategoryModel salary = await categoryNamed('工资');

      await pumpManage(tester);

      expect(
        find.byKey(const ValueKey<String>('category-manage-body')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey<String>('category-row-${food.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey<String>('category-row-${salary.id}')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('category-manage-tab-income')),
      );
      await _settle(tester);

      expect(
        find.byKey(ValueKey<String>('category-row-${salary.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey<String>('category-row-${food.id}')),
        findsNothing,
      );
    });
  });

  group('归档', () {
    testWidgets('归档后落到 is_archived=1，并挪到已归档区', (WidgetTester tester) async {
      final CategoryModel phone = await categoryNamed('通讯');
      await pumpManage(tester);

      expect(
        find.byKey(const ValueKey<String>('category-archived-header')),
        findsNothing,
        reason: '一开始不该有已归档区',
      );

      await openActions(tester, phone.id);
      await tapAction(tester, '归档');

      final CategoryModel? after = await categoryDao.getById(phone.id);
      expect(after, isNotNull);
      expect(after!.isArchived, isTrue, reason: '归档必须真的写进库');

      expect(
        find.byKey(const ValueKey<String>('category-archived-header')),
        findsOneWidget,
      );
      // 归档区默认收起：归档是用户主动说「别再让我看见它」。
      expect(
        find.byKey(ValueKey<String>('category-row-${phone.id}')),
        findsNothing,
        reason: '已归档区默认收起，格子在展开前不该占位',
      );

      await expandArchived(tester);

      // 归档项仍在（只是换了分区）：历史流水还要靠它显示名字。
      expect(
        find.byKey(ValueKey<String>('category-row-${phone.id}')),
        findsOneWidget,
      );
      // 展开后必须带「已归档」标识，不能靠透明度猜。
      expect(
        find.byKey(
          ValueKey<String>('category-archived-badge-${phone.id}'),
        ),
        findsOneWidget,
      );
    });

    // 用 test 而不是 testWidgets：这条不涉及任何 widget，
    // 而 testWidgets 的 FakeAsync 会把 riverpod 的调度 timer 留成 pending，
    // 测试末尾直接报「A Timer is still pending」。
    test('归档项不再出现在记账页的分类里', () async {
      // 直接走 provider：这条守的是「归档 = 记账时看不见」，
      // 和页面布局无关，用 provider 断言比开第二个页面更准。
      final CategoryModel phone = await categoryNamed('通讯');
      final CategoryModel food = await categoryNamed('餐饮');

      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
      );
      addTearDown(container.dispose);

      await container.read(categoryListNotifierProvider.future);
      await container
          .read(categoryListNotifierProvider.notifier)
          .setArchived(phone.id, true);
      // setArchived 会 invalidateSelf，列表回到 loading 再重新查库。
      // 不等这一次就 requireValue，拿到的是 AsyncLoading。
      await container.read(categoryListNotifierProvider.future);

      final List<CategoryModel> visible = container
          .read(categoriesOfTypeProvider(CategoryType.expense))
          .requireValue;
      expect(
        visible.any((CategoryModel c) => c.id == phone.id),
        isFalse,
        reason: '归档分类不该再出现在选择器里',
      );
      // 其他分类一个都不能被连带过滤掉。
      expect(visible.any((CategoryModel c) => c.id == food.id), isTrue);
    });

    testWidgets('恢复使用后 is_archived 归零', (WidgetTester tester) async {
      final CategoryModel phone = await categoryNamed('通讯');
      await pumpManage(tester);

      await openActions(tester, phone.id);
      await tapAction(tester, '归档');

      // 归档后格子搬进收起的分区里，得先展开才点得到。
      await expandArchived(tester);

      await openActions(tester, phone.id);
      await tapAction(tester, '恢复使用');

      final CategoryModel? after = await categoryDao.getById(phone.id);
      expect(after!.isArchived, isFalse);
      expect(
        find.byKey(const ValueKey<String>('category-archived-header')),
        findsNothing,
      );
    });
  });

  group('删除', () {
    testWidgets('有流水的分类删不掉，提示改成归档', (WidgetTester tester) async {
      final CategoryModel food = await categoryNamed('餐饮');
      final Map<String, Object?> account = (await database.query(
        'accounts',
        limit: 1,
      ))
          .first;

      // 给「餐饮」挂一笔流水：外键约束会拦住删除。
      await database.insert('transactions', <String, Object?>{
        'id': 'tx-guard',
        'amount': 100,
        'type': 'expense',
        'category_id': food.id,
        'account_id': account['id'],
        'date': 1000,
        'source_type': 'manual',
        'created_at': 1,
        'updated_at': 1,
      });

      await pumpManage(tester);
      await openActions(tester, food.id);
      await tapAction(tester, '删除');

      expect(
        find.byKey(const ValueKey<String>('category-delete-dialog')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('category-delete-confirm')),
      );
      await _settle(tester);

      expect(
        find.byKey(const ValueKey<String>('app-toast')),
        findsOneWidget,
        reason: '删除被拦住时必须给用户一条可读的提示',
      );
      expect(await categoryDao.getById(food.id), isNotNull);
    });

    testWidgets('没有流水的分类可以删掉，取消则原样保留', (WidgetTester tester) async {
      final CategoryModel phone = await categoryNamed('通讯');
      await pumpManage(tester);

      // 先点取消。
      await openActions(tester, phone.id);
      await tapAction(tester, '删除');
      await tester.tap(
        find.byKey(const ValueKey<String>('category-delete-cancel')),
      );
      await _settle(tester);
      expect(await categoryDao.getById(phone.id), isNotNull);

      // 再点确认。
      await openActions(tester, phone.id);
      await tapAction(tester, '删除');
      await tester.tap(
        find.byKey(const ValueKey<String>('category-delete-confirm')),
      );
      await _settle(tester);

      expect(await categoryDao.getById(phone.id), isNull);
      expect(
        find.byKey(ValueKey<String>('category-row-${phone.id}')),
        findsNothing,
      );
    });
  });

  group('图标选择器', () {
    testWidgets('分类弹窗里能打开图标面板并选中一个图标', (WidgetTester tester) async {
      await pumpManage(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('category-manage-add')),
      );
      await _settle(tester);
      expect(
        find.byKey(const ValueKey<String>('category-edit-dialog')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('category-icon-button')),
      );
      await _settle(tester);
      expect(
        find.byKey(const ValueKey<String>('icon-picker-sheet')),
        findsOneWidget,
      );

      // 面板里必须真的铺开图标，而不是一个空壳。
      final Finder option = find.byKey(
        const ValueKey<String>('icon-option-coffee'),
      );
      expect(option, findsOneWidget);
      await tester.tap(option);
      await _settle(tester);
      expect(
        find.byKey(const ValueKey<String>('icon-picker-sheet')),
        findsNothing,
        reason: '选完图标面板要自动收起',
      );

      // 填名字 → 保存 → 落库。
      await tester.enterText(
        find.byKey(const ValueKey<String>('category-name-field')),
        '咖啡',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('category-edit-save')),
      );
      await _settle(tester);

      final List<CategoryModel> all =
          await categoryDao.getByType(CategoryType.expense);
      final CategoryModel created =
          all.firstWhere((CategoryModel c) => c.name == '咖啡');
      expect(created.icon, 'coffee');
    });
  });

  group('图标表', () {
    test('每个分组都至少 5 个键，且键不重复、全部能解析出图标', () {
      final Set<String> seen = <String>{};
      for (final LedgerIconGroup group in LedgerIcons.groups) {
        expect(group.label, isNotEmpty);
        expect(group.keys.length, greaterThanOrEqualTo(5), reason: group.label);
        for (final String key in group.keys) {
          expect(seen.add(key), isTrue, reason: '图标键重复：$key');
          expect(LedgerIcons.isKnown(key), isTrue, reason: '未登记的键：$key');
        }
      }
      expect(seen.length, greaterThanOrEqualTo(50));
    });

    test('labelOf 能反查分组，未知键不抛异常', () {
      expect(LedgerIcons.labelOf('coffee'), LedgerIcons.groups.first.label);
      expect(LedgerIcons.labelOf('definitely-not-an-icon'), isNotEmpty);
    });
  });
}

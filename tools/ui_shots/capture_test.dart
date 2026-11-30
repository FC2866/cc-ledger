// 视觉自审用的截图导出器（不进 flutter test 默认套件，放在 tools/ 下）。
//
// 用法（推荐走包装脚本，它会找 flutter、建目录、数张数）：
//   bash tools/shots.sh              # 重出全部
//   bash tools/shots.sh --check      # 只比对，有差异退出码非 0
//   bash tools/shots.sh 16           # 只跑用例名含 16 的
// 等价裸命令：flutter test tools/ui_shots/capture_test.dart --update-goldens
// 产物：artifacts/ui_shots/*.png（已在 .gitignore 里，不入库）
// 说明文档：docs/UI_SHOTS.md
//
// 三个必须注意的点：
// 1. 测试环境没有中文字形，不加载字体会把中文渲染成方块 —— 所以用
//    FontLoader 把系统中文字体挂到 Roboto 这个默认 family 上。
//    必须优先微软雅黑（msyh.ttc）而不是黑体（simhei.ttf）：SimHei 缺
//    U+2212 减号，流水金额的「−35.00」会渲染成「□35.00」；SimHei 也缺
//    U+00A5 ￥，只剩 U+FFE5 全角版。雅黑两个都有。两个字体都挂进同一个
//    family，缺字形时引擎会在 family 内回退到下一个。
// 2. databaseFactory 必须是 NoIsolate 版：testWidgets 跑在 FakeAsync 里，
//    独立 isolate 里的真实 I/O 永远等不到，pumpAndSettle 会卡在加载圈。
// 3. matchesGoldenFile 的路径是相对本文件解析的，所以写 ../../artifacts/...
//    本文件在 tools/ui_shots/ 下，距仓库根正好两层。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/shared/widgets/ledger_backdrop.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/app/home_shell.dart';
import 'package:ledger/app/screen_search_screen.dart';
import 'package:ledger/features/analytics/presentation/screens/analytics_screen.dart';
import 'package:ledger/features/analytics/presentation/screens/year_review_screen.dart';
import 'package:ledger/features/dashboard/presentation/screens/dashboard_screen.dart';
import 'package:ledger/features/projects/presentation/project_detail_screen.dart';
import 'package:ledger/features/projects/presentation/project_hub_screen.dart';
import 'package:ledger/features/settings/presentation/category_manage_screen.dart';
import 'package:ledger/features/settings/presentation/csv_import_screen.dart';
import 'package:ledger/features/settings/presentation/assistant_defaults_screen.dart';
import 'package:ledger/features/settings/presentation/ledger_settings_screen.dart';
import 'package:ledger/features/settings/presentation/settings_screen.dart';
import 'package:ledger/features/budget/data/budget_dao.dart';
import 'package:ledger/features/budget/data/models/budget_models.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_draft_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_plan_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/recurring_draft_dao.dart';
import 'package:ledger/features/transactions/data/recurring_plan_dao.dart';
import 'package:ledger/features/transactions/domain/recurrence_schedule.dart';
import 'package:ledger/features/transactions/presentation/screens/account_list_screen.dart';
import 'package:ledger/features/transactions/presentation/screens/draft_review_screen.dart';
import 'package:ledger/features/transactions/presentation/screens/add_transaction_screen.dart';
import 'package:ledger/features/transactions/presentation/screens/recurring_plan_screen.dart';
import 'package:ledger/features/transactions/presentation/screens/snapshot_screen.dart';
import 'package:ledger/features/transactions/presentation/screens/transaction_list_screen.dart';
import 'package:ledger/features/transactions/presentation/screens/transaction_search_screen.dart';
import 'package:ledger/features/transactions/presentation/screens/tag_manage_screen.dart';
import 'package:ledger/features/settings/presentation/ledger_stats_screen.dart';
import 'package:ledger/features/budget/presentation/budget_settings_screen.dart';
import 'package:ledger/features/ai_assistant/domain/models/assistant_message.dart';
import 'package:ledger/features/ai_assistant/domain/models/cleaning_candidate.dart';
import 'package:ledger/features/ai_assistant/domain/models/insight_card_data.dart';
import 'package:ledger/features/ai_assistant/presentation/widgets/budget_pace_card.dart';
import 'package:ledger/features/ai_assistant/presentation/widgets/cleaning_card.dart';
import 'package:ledger/features/ai_assistant/presentation/widgets/comparison_mini_card.dart';
import 'package:ledger/features/ai_assistant/presentation/widgets/share_mini_card.dart';
import 'package:ledger/features/ai_assistant/presentation/widgets/ai_insight_card.dart';
import 'package:ledger/features/ai_assistant/presentation/widgets/query_result_card.dart';
import 'package:ledger/features/ai_assistant/presentation/widgets/transfer_flow_card.dart';
import 'package:ledger/features/ai_assistant/presentation/widgets/tx_draft_card.dart';
import 'package:ledger/features/ai_assistant/domain/ai/ai_result.dart';
import 'package:ledger/features/ai_assistant/domain/ai/ai_task.dart';
import 'package:ledger/features/ai_assistant/domain/models/tx_draft_item.dart';
import 'package:ledger/features/ai_assistant/domain/models/transfer_draft.dart';
import 'package:ledger/features/ai_assistant/domain/models/parsed_intent.dart';
import 'package:ledger/features/logs/data/models/operation_log_model.dart';
import 'package:ledger/features/logs/data/operation_log_dao.dart';
import 'package:ledger/features/logs/data/operation_log_text.dart';
import 'package:ledger/features/logs/presentation/screens/operation_log_screen.dart';
import 'package:ledger/features/transactions/domain/account_subtype.dart';
import 'package:ledger/shared/widgets/app_toast.dart';
import 'package:ledger/features/auto_capture/data/capture_channel.dart';
import 'package:ledger/features/auto_capture/domain/auto_capture_settings.dart';
import 'package:ledger/features/auto_capture/domain/models/capture_candidate.dart';
import 'package:ledger/features/auto_capture/presentation/providers/auto_capture_providers.dart';
import 'package:ledger/features/auto_capture/presentation/screens/auto_capture_settings_screen.dart';
import 'package:ledger/features/auto_capture/domain/capture_draft_pool.dart';
import 'package:ledger/features/auto_capture/presentation/widgets/capture_draft_pool_card.dart';
import 'package:ledger/features/auto_capture/presentation/widgets/pending_capture_card.dart';

const String _outDir = '../../artifacts/ui_shots';

/// 中文字形 + 符号字形。
///
/// 顺序有意义：雅黑在前（含 U+2212 − 和 U+00A5 ¥），黑体在后当回退。
/// 只挂一个字体时，那个字体缺哪个码位，屏幕上就是哪个方框。
Future<void> _loadCjkFont() async {
  const List<String> candidates = <String>[
    r'C:\Windows\Fonts\msyh.ttc',
    r'C:\Windows\Fonts\simhei.ttf',
  ];
  final FontLoader loader = FontLoader('Roboto');
  bool any = false;
  for (final String path in candidates) {
    final File f = File(path);
    if (!f.existsSync()) continue;
    final Uint8List bytes = await f.readAsBytes();
    loader.addFont(Future<ByteData>.value(ByteData.view(bytes.buffer)));
    any = true;
  }
  if (any) await loader.load();

  // 图标字体也必须显式加载：测试环境里 MaterialIcons 不会自动就位，
  // 所有 Icon 会渲染成方框，看起来像「图标全丢了」的假 bug。
  final File icons = File(
      r'E:\flutter\bin\cache\artifacts\material_fonts\materialicons-regular.otf');
  if (icons.existsSync()) {
    final FontLoader iconLoader = FontLoader('MaterialIcons');
    iconLoader.addFont(Future<ByteData>.value(
        ByteData.view((await icons.readAsBytes()).buffer)));
    await iconLoader.load();
  }
}

Future<void> _settle(WidgetTester tester, {int frames = 20}) async {
  for (int i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    await _loadCjkFont();
    Directory(_outDir).createSync(recursive: true);
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
  });

  tearDown(() async {
    // resetForTest 标了 @visibleForTesting，而本文件在 tool/ 下（不在 test/
    // 目录），analyzer 会判成「测试外使用测试成员」。这里确实是测试上下文，
    // 只是目录不在约定位置，所以就地压掉这一条。
    // ignore: invalid_use_of_visible_for_testing_member
    await appDb.resetForTest();
  });

  /// 造一点像真账的数据：一笔收入、几笔支出、一个项目、一笔转账。
  Future<void> seedLedger() async {
    final List<Map<String, Object?>> accounts =
        await database.query('accounts', orderBy: 'created_at ASC');
    final List<Map<String, Object?>> cats = await database.query('categories');
    String? catId(String name) {
      for (final Map<String, Object?> c in cats) {
        if (c['name'] == name) return c['id']! as String;
      }
      return null;
    }

    final String acc0 = accounts[0]['id']! as String;
    final String acc1 = accounts[1]['id']! as String;
    final int now = DateTime.now().millisecondsSinceEpoch;

    await database.insert('projects', <String, Object?>{
      'id': 'proj-shot',
      'name': '摆摊副业',
      'initial_investment': 30000,
      'budget_cents': 50000,
      'profit_target_cents': 100000,
      'status': 'active',
      'include_in_global': 0,
      'created_at': now,
    });

    // 第二个项目用持续投入口径：项目详情页的日维度看板只有它会画出来，
    // fixed 口径的 proj-shot 走的是回本进度条。
    await database.insert('projects', <String, Object?>{
      'id': 'proj-daily',
      'name': '早餐摊',
      'initial_investment': 60000,
      'budget_cents': 0,
      'profit_target_cents': 0,
      'status': 'active',
      'include_in_global': 0,
      'break_even_basis': 'cumulative',
      'created_at': now,
    });

    final List<(double, TransactionType, String?, String, int)> rows =
        <(double, TransactionType, String?, String, int)>[
      (35.0, TransactionType.expense, catId('餐饮'), '早餐 豆浆油条', 0),
      (12.5, TransactionType.expense, catId('交通'), '地铁', 1),
      (128.0, TransactionType.expense, catId('购物'), '超市', 2),
      (2800.0, TransactionType.expense, catId('居住'), '房租', 3),
      (68.0, TransactionType.expense, catId('娱乐'), '电影票', 4),
      (8200.0, TransactionType.income, catId('工资'), '本月工资', 5),
      (860.0, TransactionType.income, catId('销售收入'), '摊位营业额', 6),
    ];

    for (final (
          double amount,
          TransactionType type,
          String? cat,
          String note,
          int back
        ) in rows) {
      final TransactionModel tx = TransactionModel.create(
        amount: amount,
        type: type,
        categoryId: cat,
        accountId: back.isEven ? acc0 : acc1,
        projectId: note == '摊位营业额' ? 'proj-shot' : null,
        date: now - back * 86400000,
        note: note,
        nowMs: now,
      );
      await database.insert('transactions', tx.toMap());
    }

    // 早餐摊最近五天的日流水：日维度看板要有柱子才看得出对比。
    // 只用支出/收入两种，转账不进日维度（计算器里跳过）。
    for (int back = 4; back >= 0; back--) {
      final int day = now - back * 86400000;
      final TransactionModel spend = TransactionModel.create(
        amount: 120.0 + back * 15,
        type: TransactionType.expense,
        categoryId: catId('进货/材料'),
        accountId: acc0,
        projectId: 'proj-daily',
        date: day,
        note: '进货',
        nowMs: now,
      );
      await database.insert('transactions', spend.toMap());
      final TransactionModel earn = TransactionModel.create(
        amount: 380.0 + back * 20,
        type: TransactionType.income,
        categoryId: catId('销售收入'),
        accountId: acc0,
        projectId: 'proj-daily',
        date: day,
        note: '早市营业额',
        nowMs: now,
      );
      await database.insert('transactions', earn.toMap());
    }

    // 一条待确认草稿：首页横幅和草稿页的截图都靠它。
    // plan_id 留空 —— 外键指向周期计划，截图数据里没建计划。
    await RecurringDraftDao(database: database).insert(
      RecurringDraftModel(
        id: 'draft-shot',
        planId: null,
        name: '摊位租金',
        type: TransactionType.expense,
        amountCents: 5000,
        categoryId: catId('摊位费'),
        accountId: acc0,
        projectId: 'proj-shot',
        note: '每月固定',
        dueAt: now,
        createdAt: now,
      ),
    );
  }

  /// 给热力图专门撒一个月的分散支出。
  ///
  /// **不能并进 seedLedger**：那会让首页和明细页的截图里全是同一种「日常」，
  /// 原本那七笔有分类、有备注的示例数据就白造了。热力图是唯一需要「很多天、
  /// 很多种金额」的页面，所以它自己带一份。
  ///
  /// 只在 1 号到今天之间撒：未来格按设计是空的，撒了反而看不出这条边界。
  /// 金额 20/45/90/160/320 循环 —— 跨过四档阈值的边界，图上深浅才有层次。
  /// 周末再加 120：热力图最该说的事是「周末花得凶」，图上看不出来就等于没做。
  Future<void> seedDailySpread() async {
    final List<Map<String, Object?>> accounts =
        await database.query('accounts', orderBy: 'created_at ASC');
    final List<Map<String, Object?>> cats = await database.query('categories');
    String? catId(String name) {
      for (final Map<String, Object?> c in cats) {
        if (c['name'] == name) return c['id']! as String;
      }
      return null;
    }

    final String acc0 = accounts[0]['id']! as String;
    final DateTime today = DateTime.now();
    final int now = today.millisecondsSinceEpoch;
    const List<double> spread = <double>[20, 45, 90, 160, 320];
    for (int day = 1; day <= today.day; day++) {
      final DateTime date = DateTime(today.year, today.month, day, 12);
      final bool weekend = date.weekday >= DateTime.saturday;
      // 平时隔两天记一次，留出真正的空白格；周末不断。
      if (!weekend && day % 3 == 0) continue;
      final TransactionModel daily = TransactionModel.create(
        amount: spread[(day - 1) % spread.length] + (weekend ? 120 : 0),
        type: TransactionType.expense,
        categoryId: catId('餐饮'),
        accountId: acc0,
        date: date.millisecondsSinceEpoch,
        note: '日常',
        nowMs: now,
      );
      await database.insert('transactions', daily.toMap());
    }
  }

  /// `light` 决定挂哪套主题。
  ///
  /// 深浅两套不是同一份色板的两个亮度 —— 深色靠「比页面亮一级的色阶」分层，
  /// 浅色靠「白卡 + hairline + 轻投影」分层，所以同一张页面必须在两个模式下
  /// 各看一遍，任何一处误用 surfaceContainerHighest 都会在浅色下现形。
  Widget app(
    Widget home, {
    bool light = false,
    Map<String, String>? storeSeed,
    List<Override> extraOverrides = const <Override>[],
  }) {
    return ProviderScope(
      overrides: <Override>[
        databaseProvider.overrideWithValue(database),
        // 截图环境没有系统钥匙串，真实现会在 read/write 时抛
        // MissingPluginException —— 偏好类开关（首页三块、减少动效、
        // 上次导出时间）就永远读不到、也写不进去。换成内存实现后，
        // 每个用例都从「什么都没设过」的干净状态开始，出图才可复现。
        //
        // storeSeed 是给「默认关、要出开着的样子」那几张图用的：
        // 开关的真实值住在 SecureKeyValueStore 里，不预先种一条，
        // 自动记账组只会出成「关闭」这一种状态。
        secureKeyValueStoreProvider.overrideWithValue(
          InMemorySecureKeyValueStore(storeSeed),
        ),
        ...extraOverrides,
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: light ? AppTheme.light : AppTheme.dark,
        // 【和 main.dart 对齐】真机的页面底纹挂在 MaterialApp.builder 上，
        // 截图宿主不跟着挂，76 张对比图里就没有纹理、底色还会是纯色 ——
        // 出图与真机不是同一张画面，对比就失去意义。
        builder: (BuildContext context, Widget? child) => LedgerBackdrop.wrap(
          dark: !light,
          child: child ?? const SizedBox.shrink(),
        ),
        home: home,
      ),
    );
  }

  /// 给本月设一个总预算 + 两条分类预算。
  ///
  /// 金额是按 seedLedger 里那几笔支出算的：餐饮 35、交通 12.5、购物 128、
  /// 居住 2800 —— 总额 2975.5 元。总预算给 4000 元（还剩一千多，healthy），
  /// 餐饮给 30 元（已花 35，超支），购物给 200 元（已花 128，不到八成）。
  /// 三条正好把健康度的三态都摆出来，一张图看完。
  Future<void> seedBudget() async {
    final DateTime now = DateTime.now();
    final String month =
        BudgetMonthModel.monthKeyOf(DateTime(now.year, now.month));
    final List<Map<String, Object?>> cats = await database.query('categories');
    String? catId(String name) {
      for (final Map<String, Object?> c in cats) {
        if (c['name'] == name) return c['id']! as String;
      }
      return null;
    }

    final int nowMs = now.millisecondsSinceEpoch;
    final BudgetDao dao = BudgetDao(database: database);
    await dao.setMonthLimit(month: month, limitCents: 400000, nowMs: nowMs);
    final String? food = catId('餐饮');
    final String? shop = catId('购物');
    if (food != null) {
      await dao.setCategoryBudget(
          month: month, categoryId: food, limitCents: 3000, nowMs: nowMs);
    }
    if (shop != null) {
      await dao.setCategoryBudget(
          month: month, categoryId: shop, limitCents: 20000, nowMs: nowMs);
    }
  }

  Future<void> shot(
    WidgetTester tester,
    String name, {
    Size size = const Size(390, 844),
    Widget? home,
    bool seed = true,
    bool light = false,
    bool dailySpread = false,
    Map<String, String>? storeSeed,
    List<Override> extraOverrides = const <Override>[],
    Future<void> Function()? pre,
    Future<void> Function(WidgetTester)? after,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    if (seed) await seedLedger();
    if (dailySpread) await seedDailySpread();
    // 页面建好之后再塞数据就晚了：这一页是 AsyncNotifier 驱动的，
    // 第一次 build 读到空列表，后面不会再自己回来。
    if (pre != null) await pre();
    await tester.pumpWidget(
      app(
        home ?? const DashboardScreen(),
        light: light,
        storeSeed: storeSeed,
        extraOverrides: extraOverrides,
      ),
    );
    await _settle(tester);
    if (after != null) await after(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('$_outDir/$name.png'),
    );
  }

  /// 点一下金额条把键盘摊开，再敲几位数 —— 出图要看的是「真在打字」的样子。
  Future<void> openKeypad(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey<String>('amount-bar')));
    await _settle(tester);
    for (final String k in <String>[
      'keypad-1',
      'keypad-2',
      'keypad-dot',
      'keypad-5'
    ]) {
      await tester.tap(find.byKey(ValueKey<String>(k)));
      await tester.pump();
    }
    await _settle(tester);
  }

  testWidgets('01 dashboard', (WidgetTester tester) async {
    await shot(tester, '01-dashboard');
  });

  testWidgets('02 dashboard drawer', (WidgetTester tester) async {
    await shot(tester, '02-dashboard-drawer', after: (WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey<String>('dashboard-avatar')));
      await _settle(t);
    });
  });

  // 抽屉底部的外观切换条在白天模式下的样子必须单独看一次：选中态用的是
  // 主色 14% 淡底 + 主色字，压在白抽屉上会不会糊成一片，只有出图能答。
  testWidgets('02b dashboard drawer light', (WidgetTester tester) async {
    await shot(tester, '02b-dashboard-drawer-light', light: true,
        after: (WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey<String>('dashboard-avatar')));
      await _settle(t);
    });
  });

  testWidgets('03 add transaction', (WidgetTester tester) async {
    await shot(tester, '03-add-transaction',
        home: const AddTransactionScreen());
  });

  testWidgets('04 add transaction narrow', (WidgetTester tester) async {
    await shot(
      tester,
      '04-add-transaction-320',
      size: const Size(320, 640),
      home: const AddTransactionScreen(),
    );
  });

  // 展开态单独出图：折叠是默认，但键盘才是真正记账的那一屏，
  // 而且它是唯一会吃掉 300+ 像素高度的状态，溢出只会在这里发生。
  testWidgets('04b add transaction keypad', (WidgetTester tester) async {
    await shot(tester, '04b-add-transaction-keypad',
        home: const AddTransactionScreen(), after: openKeypad);
  });

  testWidgets('04c add transaction keypad narrow', (WidgetTester tester) async {
    await shot(tester, '04c-add-transaction-keypad-320',
        size: const Size(320, 640),
        home: const AddTransactionScreen(),
        after: openKeypad);
  });

  testWidgets('05 transaction list', (WidgetTester tester) async {
    await shot(tester, '05-transaction-list',
        home: const TransactionListScreen());
  });

  testWidgets('06 analytics', (WidgetTester tester) async {
    await shot(tester, '06-analytics', home: const AnalyticsScreen());
  });

  testWidgets('07 settings', (WidgetTester tester) async {
    await shot(tester, '07-settings', home: const SettingsScreen());
  });

  // V29：联系作者从「关于」组里的一行小字提成了独立分组。它落在设置页
  // 倒数第二个分组，首屏看不见 —— 单独出一张滚到底的图，才能验收「翻到
  // 这一屏就一定看得见」这句话。
  testWidgets('07b settings contact', (WidgetTester tester) async {
    await shot(tester, '07b-settings-contact', home: const SettingsScreen(),
        after: (WidgetTester t) async {
      // scrollUntilVisible 要的是 Scrollable 本身，'settings-body' 挂在
      // ListView 上，直接传会报 type 'ListView' is not a subtype of
      // 'Scrollable'。这里用 drag 更直白：往上拖两屏足够滚到最后一组。
      for (int i = 0; i < 2; i++) {
        await t.drag(
          find.byKey(const ValueKey<String>('settings-body')),
          const Offset(0, -600),
        );
        await _settle(t);
      }
      await _settle(t);
    });
  });

  testWidgets('07c settings contact light', (WidgetTester tester) async {
    await shot(tester, '07c-settings-contact-light',
        home: const SettingsScreen(),
        light: true, after: (WidgetTester t) async {
      for (int i = 0; i < 2; i++) {
        await t.drag(
          find.byKey(const ValueKey<String>('settings-body')),
          const Offset(0, -600),
        );
        await _settle(t);
      }
      await _settle(t);
    });
  });

  testWidgets('08 category manage', (WidgetTester tester) async {
    await shot(tester, '08-category-manage',
        home: const CategoryManageScreen());
  });

  testWidgets('09 account list', (WidgetTester tester) async {
    await shot(tester, '09-account-list', home: const AccountListScreen());
  });

  testWidgets('10 project hub', (WidgetTester tester) async {
    await shot(tester, '10-project-hub', home: const ProjectHubScreen());
  });

  testWidgets('11 recurring plans', (WidgetTester tester) async {
    await shot(tester, '11-recurring-plans', home: const RecurringPlanScreen());
  });

  testWidgets('12 snapshots', (WidgetTester tester) async {
    await shot(tester, '12-snapshots', home: const SnapshotScreen());
  });

  testWidgets('13 dashboard 320', (WidgetTester tester) async {
    await shot(tester, '13-dashboard-320', size: const Size(320, 568));
  });

  testWidgets('14 dashboard empty', (WidgetTester tester) async {
    await shot(tester, '14-dashboard-empty', seed: false);
  });

  // ---------------------------------------------------------------- 浅色模式
  //
  // 深色是手写色阶、浅色是 Material 3 的 fromSeed，两套的「分层语法」完全不同：
  // 深色页面 #0F1115、卡片比页面亮；浅色页面 #FAF8FF、surfaceContainerHighest
  // 反而比页面暗。所以浅色不能靠「深色看着对」推断，必须逐屏出图。

  testWidgets('15 dashboard light', (WidgetTester tester) async {
    await shot(tester, '15-dashboard-light', light: true);
  });

  testWidgets('16 add transaction light', (WidgetTester tester) async {
    await shot(tester, '16-add-transaction-light',
        home: const AddTransactionScreen(), light: true);
  });

  testWidgets('16b add transaction keypad light', (WidgetTester tester) async {
    await shot(tester, '16b-add-transaction-keypad-light',
        home: const AddTransactionScreen(), light: true, after: openKeypad);
  });

  testWidgets('17 analytics light', (WidgetTester tester) async {
    await shot(tester, '17-analytics-light',
        home: const AnalyticsScreen(), light: true);
  });

  testWidgets('18 settings light', (WidgetTester tester) async {
    await shot(tester, '18-settings-light',
        home: const SettingsScreen(), light: true);
  });

  testWidgets('19 account list light', (WidgetTester tester) async {
    await shot(tester, '19-account-list-light',
        home: const AccountListScreen(), light: true);
  });

  testWidgets('20 project hub light', (WidgetTester tester) async {
    await shot(tester, '20-project-hub-light',
        home: const ProjectHubScreen(), light: true);
  });

  testWidgets('21 transaction list light', (WidgetTester tester) async {
    await shot(tester, '21-transaction-list-light',
        home: const TransactionListScreen(), light: true);
  });

  testWidgets('22 category manage light', (WidgetTester tester) async {
    await shot(tester, '22-category-manage-light',
        home: const CategoryManageScreen(), light: true);
  });

  testWidgets('23 dashboard light 320', (WidgetTester tester) async {
    await shot(tester, '23-dashboard-light-320',
        size: const Size(320, 568), light: true);
  });

  // 320 宽 + 浅色是最挤的组合：白卡 + hairline 本身占掉视觉余量，
  // 分类五列在 320 上每格只有 56 逻辑像素，浅色底再压一层就更容易糊。
  testWidgets('24 add transaction light 320', (WidgetTester tester) async {
    await shot(tester, '24-add-transaction-light-320',
        size: const Size(320, 640),
        home: const AddTransactionScreen(),
        light: true);
  });

  testWidgets('25 analytics light 320', (WidgetTester tester) async {
    await shot(tester, '25-analytics-light-320',
        size: const Size(320, 640), home: const AnalyticsScreen(), light: true);
  });

  // ---------------------------------------------------------------- P3 新增
  //
  // 这三张对应指令 23 的模块一（日维度看板）与模块二（待确认草稿）：
  // 项目详情页的 fixed / cumulative 两套底部区块长得完全不同，
  // 只出一张看不出「持续投入为什么不给进度条」。

  testWidgets('26 project detail fixed', (WidgetTester tester) async {
    await shot(tester, '26-project-detail-fixed',
        home: const ProjectDetailScreen(projectId: 'proj-shot'));
  });

  testWidgets('27 project detail cumulative', (WidgetTester tester) async {
    await shot(tester, '27-project-detail-cumulative',
        home: const ProjectDetailScreen(projectId: 'proj-daily'));
  });

  testWidgets('28 draft review', (WidgetTester tester) async {
    // 先勾上那一条：不勾的话底部两个按钮是禁用态，
    // 截图看不出「确认记账」是主按钮。
    await shot(tester, '28-draft-review', home: const DraftReviewScreen(),
        after: (WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey<String>('draft-card-draft-shot')));
      await _settle(t);
    });
  });

  // ---------------------------------------------------------------- UI 触达改造
  //
  // 这三张对应「选项组不该铺满整行」那一轮改造：筛选面板改成可折叠分组、
  // 周期账单的频率与日期收成靠左胶囊。出图是为了确认收起之后一屏能看全，
  // 而且折叠态还留得下「这组有几个条件」的角标。

  testWidgets('29 filter sheet', (WidgetTester tester) async {
    await shot(tester, '29-filter-sheet', home: const TransactionListScreen(),
        after: (WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey<String>('txlist-filter')));
      await _settle(t);
    });
  });

  testWidgets('30 recurring editor', (WidgetTester tester) async {
    await shot(tester, '30-recurring-editor', home: const RecurringPlanScreen(),
        after: (WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey<String>('recurring-add')));
      await _settle(t);
    });
  });

  testWidgets('31 recurring day picker', (WidgetTester tester) async {
    await shot(tester, '31-recurring-day-picker',
        home: const RecurringPlanScreen(), after: (WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey<String>('recurring-add')));
      await _settle(t);
      await t.tap(find.byKey(const ValueKey<String>('recurring-day-pill')));
      await _settle(t);
    });
  });

  // ---------------------------------------------------------------- 第三批新增
  //
  // 热力图是这一批唯一一块「整张新面板」：七列日历格在 390 上每格约 42 逻辑像素，
  // 到 320 上只剩 33 —— 中间还要让出 5 像素间隙和 6 像素圆角，挤不挤只有出图能看出来。
  // 选中态也必须拍：四档深浅是主色透明度叠出来的，浅色底上最容易糊成一片。

  /// 把复盘页滚到热力图，再点今天那一格。
  ///
  /// 复盘页是懒构建的 ListView，热力图在第三段，不滚就根本不会被建出来；
  /// 滚到之后还要 ensureVisible —— 它可能刚好卡在屏幕下沿，露出半行但点不到。
  /// 点「今天」而不是某个固定日号：种子数据里今天必有一笔早餐，格子不会是空的，
  /// 而且今天的格子一定不是未来格（未来格按设计连点击层都没有）。
  Future<void> openHeatmap(WidgetTester tester) async {
    // 【先切到「明细」段（V14 / P0-3）】复盘页改成三段切换之后，热力图
    // 只在明细段里存在 —— 停在默认的总览段，滚到底也找不到它。
    // 这一步必须放在找 body 之前：切段会把滚动位置重置到顶部。
    await tester.tap(
      find.byKey(const ValueKey<String>('analytics-segment-detail')),
    );
    await _settle(tester);
    final Finder body = find.byKey(const ValueKey<String>('analytics-body'));
    final Finder heatmap = find.byKey(const ValueKey<String>('month-heatmap'));
    for (int i = 0; i < 10 && heatmap.evaluate().isEmpty; i++) {
      await tester.drag(body, const Offset(0, -220));
      await _settle(tester, frames: 6);
    }
    // ensureVisible 只保证「露出来」，而热力图有六行 —— 露一行也算露出来，
    // 于是图会被顶到屏幕上方只留最后两行。这里自己给对齐位置：顶部留一成，
    // 剩下整块交给它，标题和星期表头才一起进画面。
    await Scrollable.ensureVisible(
      tester.element(heatmap),
      alignment: 0.16,
      duration: Duration.zero,
    );
    await _settle(tester);
    // 点 1 号而不是今天：今天在最后一行，点它会再把图顶上去。
    await tester.tap(find.byKey(const ValueKey<String>('heatmap-cell-1')));
    await _settle(tester);
  }

  testWidgets('32 analytics heatmap', (WidgetTester tester) async {
    await shot(tester, '32-analytics-heatmap',
        home: const AnalyticsScreen(), dailySpread: true, after: openHeatmap);
  });

  testWidgets('33 analytics heatmap light 320', (WidgetTester tester) async {
    await shot(tester, '33-analytics-heatmap-light-320',
        size: const Size(320, 640),
        home: const AnalyticsScreen(),
        light: true,
        dailySpread: true,
        after: openHeatmap);
  });

  // ---------------------------------------------------------------- V5 动线批
  //
  // 这一批改的是「入口放哪儿」，全是布局题，只有出图能确认：
  // 账本设置页要在 390 上一屏放下四行且不显得空；周期页右上角那个角标
  // 不能压到图标本身；筛选面板全部展开后仍然滚得动、每组的角标对得上。

  testWidgets('34 ledger settings', (WidgetTester tester) async {
    await shot(tester, '34-ledger-settings',
        home: const LedgerSettingsScreen(), seed: false);
  });

  testWidgets('34b ledger settings light', (WidgetTester tester) async {
    await shot(tester, '34b-ledger-settings-light',
        home: const LedgerSettingsScreen(), seed: false, light: true);
  });

  /// 种子里那条草稿让右上角挂出「1」的角标 —— 角标是 Positioned 到图标右上角的，
  /// 压在 AppBar 的 48 高度里会不会被裁，只有出图能看出来。
  ///
  /// 另外补一条计划：种子数据里没有周期计划，只挂角标会拍出一张空页，
  /// 报告里看起来像「这一页没做完」。
  testWidgets('35 recurring with draft badge', (WidgetTester tester) async {
    await shot(tester, '35-recurring-draft-badge',
        home: const RecurringPlanScreen(), pre: () async {
      final List<Map<String, Object?>> accounts =
          await database.query('accounts', orderBy: 'created_at ASC');
      final int now = DateTime.now().millisecondsSinceEpoch;
      await RecurringPlanDao(database: database).insert(
        RecurringPlanModel(
          id: 'plan-shot',
          name: '摊位租金',
          type: TransactionType.expense,
          amountCents: 500000,
          accountId: accounts.first['id']! as String,
          frequency: RecurrenceFrequency.monthly,
          dayOfMonth: 1,
          nextDueAt: now,
          createdAt: now,
        ),
      );
    });
  });

  /// 把除「类型」外的分组全点开：收起态只露标题和角标，展开态要确认
  /// 组与组之间还留得下间距，不会糊成一整片输入框。
  testWidgets('36 filter sheet all expanded', (WidgetTester tester) async {
    await shot(tester, '36-filter-sheet-expanded',
        home: const TransactionListScreen(), after: (WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey<String>('txlist-filter')));
      await _settle(t);
      for (final String g in <String>['amount', 'keyword', 'project']) {
        await t.tap(find.byKey(ValueKey<String>('filter-group-' + g)));
        await _settle(t, frames: 6);
      }
      await _settle(t);
    });
  });
  // ---------------------------------------------------------------- V7 落地批
  //
  // 这一批是「把已有的数据摆到台面上」：搜索、家底计数、标签。
  // 三张图各盯一件事 —— 搜索页的空态有没有把「能搜什么」说清楚、
  // 家底页九行数字在 390 上会不会挤成一片、标签胶囊和「+ 标签」按钮
  // 在备注下面还留不留得下呼吸。

  /// 给前几笔流水挂上标签，标签管理页才有行可看。
  ///
  /// 走 update 而不是重新 insert：种子里那些流水带着分类和项目，
  /// 重造一遍会让首页与明细页的截图跟着变。
  Future<void> seedTags() async {
    final List<Map<String, Object?>> rows = await database.query(
      'transactions',
      columns: <String>['id'],
      orderBy: 'created_at ASC',
      limit: 4,
    );
    const List<List<String>> tagSets = <List<String>>[
      <String>['进货', '摊位'],
      <String>['进货'],
      <String>['报销'],
      <String>['孩子的'],
    ];
    for (int i = 0; i < rows.length && i < tagSets.length; i++) {
      await database.update(
        'transactions',
        <String, Object?>{
          'tags': TransactionModel.encodeTags(tagSets[i]),
        },
        where: 'id = ?',
        whereArgs: <Object?>[rows[i]['id']],
      );
    }
  }

  testWidgets('37 transaction search', (WidgetTester tester) async {
    await shot(tester, '37-transaction-search',
        home: const TransactionSearchScreen(), after: (WidgetTester t) async {
      await t.enterText(
        find.byKey(const ValueKey<String>('search-field')),
        '早餐',
      );
      await _settle(t);
    });
  });

  testWidgets('38 ledger stats', (WidgetTester tester) async {
    await shot(tester, '38-ledger-stats',
        home: const LedgerStatsScreen(), pre: seedTags);
  });

  testWidgets('39 tag manage', (WidgetTester tester) async {
    await shot(tester, '39-tag-manage',
        home: const TagManageScreen(), pre: seedTags);
  });

  /// 标签胶囊长在备注下面：要确认「+ 标签」按钮和已经加上的胶囊
  /// 是同一行语义，而不是看起来像两个独立控件。
  testWidgets('40 add transaction tag', (WidgetTester tester) async {
    await shot(tester, '40-add-transaction-tag',
        home: const AddTransactionScreen(),
        pre: seedTags, after: (WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey<String>('add-tx-tag-add')));
      await _settle(t);
      await t.enterText(
        find.byKey(const ValueKey<String>('tag-picker-input')),
        '打车',
      );
      await _settle(t);
      await t.tap(find.byKey(const ValueKey<String>('tag-picker-confirm')));
      await _settle(t);
    });
  });

  // ---------------------------------------------------------------- V8 预算批

  /// 首页摘要卡最下面那一行：预算环 + 剩余额度。
  /// 这张图要看的是「环和上面两个数字是不是同一档字号、同一行基线」，
  /// 以及百分比在 52 像素的环里还读不读得清。
  testWidgets('41 dashboard budget ring', (WidgetTester tester) async {
    await shot(tester, '41-dashboard-budget-ring', pre: seedBudget);
  });

  /// 预算设置页：总额度 + 两条分类预算，三种健康度同屏。
  testWidgets('42 budget settings', (WidgetTester tester) async {
    await shot(tester, '42-budget-settings',
        home: const BudgetSettingsScreen(), pre: seedBudget);
  });

  /// 浅色模式下的同一页。深色靠亮度分层，浅色靠阴影与灰阶，
  /// 三态颜色在浅底上会不会脏，只有换一套主题才看得出来。
  testWidgets('43 budget settings light', (WidgetTester tester) async {
    await shot(tester, '43-budget-settings-light',
        home: const BudgetSettingsScreen(), pre: seedBudget, light: true);
  });
  // ---------------------------------------------------------------- V9 三件套批
  //
  // 这一批三张图各盯一件事：操作日志页的日期分组与动作色点、
  // 复盘排行切到账户维度后行文案还认不认得出是谁、
  // 信用卡账户多出来的「额度 / 可用」一行会不会把账户卡撑散。

  /// 造一份「真用过一阵子」的日志。
  ///
  /// 不走真实写路径：那些写路径的留痕已经在单测里逐条验过文案，
  /// 而这张图要看的是**页面**——日期头、色点、金额右对齐、分隔线、
  /// 底部那句「只在这台手机上」。所以直接用 OperationLogText 生成同样的
  /// 文案（它正是写路径调用的那一层），再把时间戳铺到四个不同的日子上。
  ///
  /// 时间不用「now 减 N 小时」：凌晨跑截图时减 3 小时就滑到昨天去了，
  /// 日期分组会少一组。改成以「今天零点」为锚点往前推，分组才稳定。
  Future<void> seedLogs() async {
    final List<Map<String, Object?>> accounts =
        await database.query('accounts', orderBy: 'created_at ASC');
    final List<Map<String, Object?>> cats = await database.query('categories');
    String? catId(String name) {
      for (final Map<String, Object?> c in cats) {
        if (c['name'] == name) return c['id']! as String;
      }
      return null;
    }

    final String acc0 = accounts[0]['id']! as String;
    final String acc1 = accounts[1]['id']! as String;
    final DateTime now = DateTime.now();
    // 【时刻必须钉死】原先用 now.millisecondsSinceEpoch，卡片右侧那列时间
    // 会跟着跑测试的分钟走 —— 基线是在 09:xx 出的，11:56 再跑就必然差几个
    // 像素（实测 116px / 0.01%），每次都要人肉判「这差异是不是真的」。
    // 钉到当天 09:00：日期分组（今天/昨天）仍然正确，时分永远不变。
    final int today0 =
        DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    final int nowMs = today0 + 9 * 3600000;
    final String month =
        now.year.toString() + '-' + now.month.toString().padLeft(2, '0');

    final TransactionModel breakfast = TransactionModel.createFromCents(
      amountCents: 3500,
      type: TransactionType.expense,
      categoryId: catId('餐饮'),
      accountId: acc0,
      note: '早餐 豆浆油条',
      nowMs: nowMs,
    );
    final TransactionModel breakfastUp = breakfast.copyWith(amountCents: 5000);
    final TransactionModel shop = TransactionModel.createFromCents(
      amountCents: 12800,
      type: TransactionType.expense,
      categoryId: catId('购物'),
      accountId: acc1,
      note: '超市',
      nowMs: nowMs,
    );
    final String breakfastText = OperationLogText.describeTransaction(
      breakfast,
      categoryName: '餐饮',
      accountName: accounts[0]['name']! as String,
    );
    final String shopText = OperationLogText.describeTransaction(
      shop,
      categoryName: '购物',
      accountName: accounts[1]['name']! as String,
    );

    final List<OperationLogModel> rows = <OperationLogModel>[
      OperationLogModel.create(
        action: OperationAction.update,
        targetType: OperationTarget.transaction,
        targetId: breakfast.id,
        summary:
            OperationLogText.updated(breakfast, breakfastUp, breakfastText),
        amountCents: 5000,
        nowMs: nowMs,
      ),
      OperationLogModel.create(
        action: OperationAction.reconcile,
        targetType: OperationTarget.account,
        targetId: acc1,
        summary: OperationLogText.reconciled(
          accountName: accounts[1]['name']! as String,
          beforeCents: 120000,
          afterCents: 115000,
        ),
        amountCents: 5000,
        nowMs: today0 + 1000,
      ),
      OperationLogModel.create(
        action: OperationAction.budgetSet,
        targetType: OperationTarget.budget,
        summary: OperationLogText.budgetChanged(
            month: month, scope: '本月总额度', limitCents: 300000),
        amountCents: 300000,
        nowMs: today0 - 3 * 3600000,
      ),
      OperationLogModel.create(
        action: OperationAction.batchUpdate,
        targetType: OperationTarget.transaction,
        summary: OperationLogText.batchUpdated(12, '归属'),
        nowMs: today0 - 5 * 3600000,
      ),
      OperationLogModel.create(
        action: OperationAction.delete,
        targetType: OperationTarget.transaction,
        targetId: shop.id,
        summary: OperationLogText.deleted(shop, shopText),
        amountCents: 12800,
        nowMs: today0 - 8 * 3600000,
      ),
      OperationLogModel.create(
        action: OperationAction.batchDelete,
        targetType: OperationTarget.transaction,
        summary: OperationLogText.batchDeleted(12, 42000),
        amountCents: 42000,
        nowMs: today0 - 27 * 3600000,
      ),
      OperationLogModel.create(
        action: OperationAction.accountEdit,
        targetType: OperationTarget.account,
        summary: OperationLogText.accountChanged(
            accounts[1]['name']! as String, <String>['名称', '类型']),
        nowMs: today0 - 29 * 3600000,
      ),
      OperationLogModel.create(
        action: OperationAction.restore,
        targetType: OperationTarget.snapshot,
        summary: OperationLogText.restored('月初基线', 37),
        nowMs: today0 - 51 * 3600000,
      ),
      OperationLogModel.create(
        action: OperationAction.create,
        targetType: OperationTarget.transaction,
        targetId: breakfast.id,
        summary: OperationLogText.created(breakfast, breakfastText),
        amountCents: 3500,
        nowMs: today0 - 53 * 3600000,
      ),
    ];

    final OperationLogDao dao = OperationLogDao(database: database);
    for (final OperationLogModel row in rows) {
      await dao.write(row);
    }
  }

  /// 把招商银行那张卡改成信用卡，并给一个额度。
  ///
  /// 走 update 而不是重造账户：种子里四张账户的 created_at 顺序
  /// 决定了首页摘要卡与账户页的排列，重造会让别的截图跟着变。
  Future<void> seedCreditAccount() async {
    final List<Map<String, Object?>> accounts =
        await database.query('accounts', orderBy: 'created_at ASC');
    final String id = accounts[2]['id']! as String;
    await database.update(
      'accounts',
      <String, Object?>{
        'subtype': AccountSubtype.credit.value,
        'credit_limit_cents': 2000000,
        // 信用卡的余额是「欠了多少」，所以配 kind=liability：净值里扣一笔，
        // 账户页「负债 / 信用」那一格才有数，口径才算讲清楚。
        'kind': 'liability',
        'balance': 1200000,
      },
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  testWidgets('44 operation log', (WidgetTester tester) async {
    await shot(tester, '44-operation-log',
        home: const OperationLogScreen(), pre: seedLogs);
  });

  /// 切到账户维度，再把维度条顶到屏幕上方：要确认四行「微信钱包 / 支付宝 /
  /// 招商银行 / 现金」的名字是账户名而不是分类名，以及切换后选中态只亮一颗。
  Future<void> openRankingByAccount(WidgetTester tester) async {
    // 排行同理：维度条在「排行」段里，不切段滚不出来。
    await tester.tap(
      find.byKey(const ValueKey<String>('analytics-segment-ranking')),
    );
    await _settle(tester);
    final Finder body = find.byKey(const ValueKey<String>('analytics-body'));
    final Finder bar =
        find.byKey(const ValueKey<String>('ranking-dimension-bar'));
    for (int i = 0; i < 12 && bar.evaluate().isEmpty; i++) {
      await tester.drag(body, const Offset(0, -260));
      await _settle(tester, frames: 6);
    }
    await tester
        .tap(find.byKey(const ValueKey<String>('ranking-dimension-account')));
    await _settle(tester);
    await Scrollable.ensureVisible(
      tester.element(bar),
      alignment: 0.1,
      duration: Duration.zero,
    );
    await _settle(tester);
  }

  testWidgets('45 analytics ranking by account', (WidgetTester tester) async {
    await shot(tester, '45-analytics-ranking-account',
        home: const AnalyticsScreen(), after: openRankingByAccount);
  });

  /// 信用卡账户卡多出来的一行「额度 … · 可用 …」。
  ///
  /// 要确认的是这一行没有把名称和余额挤成两行，也没被右边三个动作压住。
  testWidgets('46 account credit card', (WidgetTester tester) async {
    await shot(tester, '46-account-credit-card',
        home: const AccountListScreen(), pre: seedCreditAccount);
  });

  /// 账户编辑弹窗：子类型五颗胶囊 + 信用卡才出现的额度输入。
  testWidgets('47 account credit dialog', (WidgetTester tester) async {
    await shot(tester, '47-account-credit-dialog',
        home: const AccountListScreen(),
        pre: seedCreditAccount, after: (WidgetTester t) async {
      final List<Map<String, Object?>> accounts =
          await database.query('accounts', orderBy: 'created_at ASC');
      final String id = accounts[2]['id']! as String;
      await t.tap(find.byKey(ValueKey<String>('account-edit-' + id)));
      await _settle(t);
    });
  });

  /// 把一段 CSV 塞进剪贴板，再点「粘贴 CSV 文本」。
  ///
  /// 走真实入口而不是直接 setState：这一页的重点就是「粘进来之后先看到什么」，
  /// 绕过入口拍到的预检卡不算验过。
  Future<void> pasteCsv(WidgetTester tester, List<String> lines) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': lines.join('\r\n')};
        }
        return null;
      },
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tester.tap(find.byKey(const ValueKey<String>('csv-import-paste')));
    await _settle(tester, frames: 12);
  }

  /// 导出器写出来的那十一列，顺序就是导出的顺序。
  const String csvHeader = '"日期","时间","类型","金额(元)","分类","账户","转入账户",'
      '"归属","备注","标签","来源"';

  testWidgets('48 csv import idle', (WidgetTester tester) async {
    await shot(tester, '48-csv-import-idle', home: const CsvImportScreen());
  });

  /// 预检卡：五笔全能进（其中一笔的「夜宵」分类还不存在，会顺手建出来），
  /// 支出合计 239.00、收入 8200.00 —— 数字必须一眼能对上，
  /// 否则用户点「导入」时心里没有底。
  testWidgets('49 csv import plan', (WidgetTester tester) async {
    await shot(
      tester,
      '49-csv-import-plan',
      home: const CsvImportScreen(),
      after: (WidgetTester t) async {
        await pasteCsv(t, <String>[
          csvHeader,
          '"2026-11-29","08:15","支出","35.00","餐饮","招商银行","","","午饭","","手动"',
          '"2026-11-29","12:40","支出","52.00","餐饮","支付宝","","","外卖","工作日","手动"',
          '"2026-11-28","19:20","支出","128.00","购物","招商银行","","","超市","","手动"',
          '"2026-11-28","21:05","支出","24.00","夜宵","微信钱包","","","烧烤","","手动"',
          '"2026-11-27","09:00","收入","8200.00","工资","招商银行","","","本月工资","","手动"',
        ]);
      },
    );
  });

  /// 坏行单独一块：日期读不出来、金额为 0、账户名对不上 ——
  /// 三条都不该拖累第四行，按钮上写的仍然是「导入这 1 笔」。
  testWidgets('50 csv import issues', (WidgetTester tester) async {
    await shot(
      tester,
      '50-csv-import-issues',
      home: const CsvImportScreen(),
      after: (WidgetTester t) async {
        await pasteCsv(t, <String>[
          csvHeader,
          '"2026-13-01","08:15","支出","35.00","餐饮","招商银行","","","日期写错","","手动"',
          '"2026-11-29","08:15","支出","0.00","餐饮","招商银行","","","金额为零","","手动"',
          '"2026-11-29","08:15","支出","35.00","餐饮","那张不存在的卡","","","账户写错","","手动"',
          '"2026-11-29","08:15","支出","35.00","餐饮","招商银行","","","午饭","","手动"',
        ]);
      },
    );
  });
  // ---------------------------------------------------------------- V11 收尾批
  //
  // 这两张盯的是「点下去之前心里有没有底」：确认框把「写几笔、不能撤销、
  // 要不要先存快照」三件事一次说完；没有可导入文件时，弹窗直接把目录路径
  // 摆出来并给一键复制 —— 提示语谁都会写，写完之后用户仍然只按一个键，
  // 那就等于没写。

  /// 确认框：默认勾着「先存一份快照再导入」，因为这是唯一一条退路。
  testWidgets('51 csv import confirm', (WidgetTester tester) async {
    await shot(
      tester,
      '51-csv-import-confirm',
      home: const CsvImportScreen(),
      after: (WidgetTester t) async {
        await pasteCsv(t, <String>[
          csvHeader,
          '"2026-11-29","08:15","支出","35.00","餐饮","招商银行","","","午饭","","手动"',
          '"2026-11-28","19:20","支出","128.00","购物","招商银行","","","超市","","手动"',
        ]);
        await t.tap(find.byKey(const ValueKey<String>('csv-import-execute')));
        await _settle(t, frames: 12);
      },
    );
  });

  /// 导出目录里一个 CSV 都没有时的弹窗：路径可选中、可复制。
  testWidgets('52 csv import no file', (WidgetTester tester) async {
    await shot(
      tester,
      '52-csv-import-no-file',
      home: const CsvImportScreen(),
      after: (WidgetTester t) async {
        await t.tap(find.byKey(const ValueKey<String>('csv-import-pick')));
        await _settle(t, frames: 16);
      },
    );
  });
  // ---------------------------------------------------------------- V12 收口批
  //
  // 四张图各盯一件事：
  // 53 记账页键盘展开时底部是「确定金额」（两段式第一级）
  // 54 项目看板底部的「已归档（N）」折叠区（归档后仍有入口）
  // 55 摘要卡的环比行与预算环的「日均 · 剩余天数」
  // 56 分类格下面的「笔数 · 占比」

  /// 键盘展开、金额已经敲进去：此刻底部按钮必须是「确定金额」。
  ///
  /// 这一张的看点是「按钮含义与用户意图对齐」—— 敲完 12.5 之后下一个动作
  /// 是选分类，按钮却写着「确定记账」，人就只能去找金额条右边那个小箭头。
  testWidgets('53 add transaction confirm amount', (WidgetTester tester) async {
    await shot(tester, '53-add-transaction-confirm-amount',
        home: const AddTransactionScreen(), after: openKeypad);
  });

  /// 造一个已归档项目：看板底部要出现「已归档（1）」而不是什么都不显示。
  Future<void> seedArchivedProject() async {
    await database.insert('projects', <String, Object?>{
      'id': 'proj-archived',
      'name': '去年那摊',
      'initial_investment': 20000,
      'budget_cents': 0,
      'profit_target_cents': 0,
      'status': 'archived',
      'include_in_global': 0,
      'break_even_basis': 'fixed',
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// 展开归档区：要确认「恢复」按钮真的在，而且名字没被截成省略号。
  testWidgets('54 project archived section', (WidgetTester tester) async {
    await shot(
      tester,
      '54-project-archived-section',
      home: const ProjectHubScreen(),
      pre: seedArchivedProject,
      after: (WidgetTester t) async {
        final Finder header =
            find.byKey(const ValueKey<String>('project-archived-header'));
        await Scrollable.ensureVisible(t.element(header),
            alignment: 0.75, duration: Duration.zero);
        await _settle(t);
        await t.tap(header);
        await _settle(t);
      },
    );
  });

  /// 首页：收支两项下面的环比小字 + 预算环第三行的「日均 … · … 天」。
  testWidgets('55 dashboard delta and daily allowance',
      (WidgetTester tester) async {
    await shot(tester, '55-dashboard-delta',
        home: const DashboardScreen(), pre: seedBudget);
  });

  /// 分类管理：每格名字下面多一行「23 笔 · 18%」。
  testWidgets('56 category usage', (WidgetTester tester) async {
    await shot(tester, '56-category-usage', home: const CategoryManageScreen());
  });

  // ---------------------------------------------------------------- V14 批

  /// 流水页的月份条：左边「8 月」带翻页箭头，右边「支出 3,010.50 · 收入 8,500」。
  ///
  /// 这一张要看的是「月份和合计在同一行、谁也没把谁挤成两行」。
  /// 320 宽下金额如果换行，就说明 maxLines 与 ellipsis 没起作用。
  testWidgets('57 transaction list month bar', (WidgetTester tester) async {
    await shot(tester, '57-transaction-list-month-bar',
        home: const TransactionListScreen());
  });

  /// 复盘页页内三段：概览 / 明细 / 排行。
  ///
  /// 拍的是「切到明细」那一段 —— 热力图只在明细段里，段没切对就拍不到，
  /// 这一点在 V14 已经害三条截图红过一次（见 docs/UI_SHOTS.md）。
  testWidgets('58 analytics segment detail', (WidgetTester tester) async {
    await shot(tester, '58-analytics-segment-detail',
        home: const AnalyticsScreen(), after: (WidgetTester t) async {
      await t
          .tap(find.byKey(const ValueKey<String>('analytics-segment-detail')));
      await _settle(t);
    });
  });

  /// 功能搜索：空查询时按组列出全部入口（记账 / 复盘 / 账本设置 / 数据 / 云同步 / 其他）。
  testWidgets('59 screen search all', (WidgetTester tester) async {
    await shot(tester, '59-screen-search',
        home: const ScreenSearchScreen(), seed: false);
  });

  /// 功能搜索敲「备份」之后只剩一条 —— 中文标题命中，不是拼音。
  testWidgets('60 screen search hit', (WidgetTester tester) async {
    await shot(tester, '60-screen-search-hit',
        home: const ScreenSearchScreen(initialQuery: '备份'), seed: false);
  });

  /// 年度回顾：12 根月柱 + 总额卡 + 七个高光行。
  ///
  /// 数据要跨满 12 个月才有柱状图可看，seedLedger 只铺本月，
  /// 所以这里自己撒一份全年流水（每个月 3 笔，金额逐月递增，
  /// 让柱子有高低差；7 月留空，用来看空月那根 2px 细线）。
  testWidgets('61 year review', (WidgetTester tester) async {
    await shot(tester, '61-year-review', home: const YearReviewScreen(),
        pre: () async {
      final List<Map<String, Object?>> accounts =
          await database.query('accounts', orderBy: 'created_at ASC');
      final List<Map<String, Object?>> cats =
          await database.query('categories');
      String? catId(String name) {
        for (final Map<String, Object?> c in cats) {
          if (c['name'] == name) return c['id']! as String;
        }
        return null;
      }

      final String acc0 = accounts[0]['id']! as String;
      final int year = DateTime.now().year;
      final int now = DateTime.now().millisecondsSinceEpoch;
      for (int month = 1; month <= 12; month++) {
        if (month == 7) continue;
        // 金额按「一个普通上班族一个月三四千块」的量级给：太大
        // 会让年度总额冲到六位数，看着像假数据。
        final int base = 800 + month * 120;
        for (int i = 0; i < 3; i++) {
          final DateTime date = DateTime(year, month, 4 + i * 8, 12);
          final TransactionModel row = TransactionModel.create(
            amount: base + i * 90,
            type: TransactionType.expense,
            categoryId: catId(<String>['餐饮', '购物', '交通'][i]),
            accountId: acc0,
            date: date.millisecondsSinceEpoch,
            note: '月度',
            nowMs: now,
          );
          await database.insert('transactions', row.toMap());
        }
        // 每个月再补一笔工资：只有支出的话年度结余会是四万多的负数，
        // 看着像坏了。工资逐月涨一点，也让「进账最多的月」有得比。
        final TransactionModel pay = TransactionModel.create(
          amount: 9000 + month * 260,
          type: TransactionType.income,
          categoryId: catId('工资'),
          accountId: acc0,
          date: DateTime(year, month, 5, 9).millisecondsSinceEpoch,
          note: '月薪',
          nowMs: now,
        );
        await database.insert('transactions', pay.toMap());
      }
    });
  });

  // ---------------------------------------------------------------- V15 批

  /// 复盘页的「流水」段（V31）：原来底部第二个 tab 的流水明细并到这里。
  ///
  /// 这一段和其它三段长得不一样 —— 它不走 ListView，而是一整块自滚区域。
  /// 单独拍一张是为了守住三件事：段按钮是四格不是三格、流水页头压得住、
  /// 底部悬浮胶囊没有把最后几行流水吃掉（reserve 算错就会吃掉）。
  testWidgets('62 analytics segment ledger', (WidgetTester tester) async {
    await shot(tester, '62-analytics-segment-ledger',
        home: const AnalyticsScreen(), after: (WidgetTester t) async {
      await t
          .tap(find.byKey(const ValueKey<String>('analytics-segment-ledger')));
      await _settle(t);
    });
  });

  /// 320 宽下的流水段（V31）：最挤的组合。
  ///
  /// 四格分段按钮在 320 上每格只有 70，中文字两字一挤就会换行；
  /// 流水行的「分类名 + 日期·账户·备注」也要能在窄屏收住不溢出。
  testWidgets('62b analytics segment ledger 320', (WidgetTester tester) async {
    await shot(tester, '62b-analytics-segment-ledger-320',
        size: const Size(320, 640),
        home: const AnalyticsScreen(), after: (WidgetTester t) async {
      await t
          .tap(find.byKey(const ValueKey<String>('analytics-segment-ledger')));
      await _settle(t);
    });
  });

  /// 应用主壳：四个 tab + 悬浮胶囊 + 中央凸起的「记一笔」。
  ///
  /// 这一张要看的是结构而不是内容：34 号页头、胶囊有没有真的浮在内容上、
  /// 中央那颗橙圆有没有比胶囊高出一截、四个 tab 的选中态是否只有首页亮。
  testWidgets('63 home shell', (WidgetTester tester) async {
    await shot(tester, '63-home-shell', home: const HomeShell());
  });

  /// 切到「聊聊」tab：同一套壳，换成账本助手的三段式骨架。
  testWidgets('64 home shell chat', (WidgetTester tester) async {
    await shot(tester, '64-home-shell-chat', home: const HomeShell(),
        after: (WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey<String>('home-tab-chat')));
      await _settle(t);
    });
  });

  /// 切到复盘 tab：页头 + 整宽三段分段控件 + 趋势图。
  testWidgets('65 home shell analytics', (WidgetTester tester) async {
    await shot(tester, '65-home-shell-analytics', home: const HomeShell(),
        after: (WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey<String>('home-tab-analytics')));
      await _settle(t);
    });
  });

  /// 320 宽下的「聊聊」空态（V31）：六个快捷胶囊全要收住不溢出。
  ///
  /// 这些胶囊是自适应宽度的 Wrap，「今天花了多少」那一颗在 320 上占掉
  /// 三分之二行宽 —— 一旦有一颗超过屏宽，整行会被推出去，看起来像被裁掉。
  testWidgets('64b home shell chat 320', (WidgetTester tester) async {
    await shot(tester, '64b-home-shell-chat-320',
        size: const Size(320, 640),
        home: const HomeShell(), after: (WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey<String>('home-tab-chat')));
      await _settle(t);
    });
  });
  // ---------------------------------------------------------- V31 二期卡片
  //
  // 这四张卡是「聊聊」二期的全部新增面：预算水位、环比对比、分类占比、
  // 整理账单。它们不能靠聊天驱动出图 —— 出图要求可复现，而聊天的意图解析
  // 依赖当前账本与时间；所以这里直接喂定好的 CardData，卡片的渲染逻辑
  // 与真实链路是同一份代码，只是数据来源换成了字面量。
  //
  // 四张都放在 390 宽、顶部对齐的窄宿主里，不是为了好看，是为了让卡片
  // 贴着屏幕左边缘 —— 卡片自身有 16 的内边距，一眼就能看出有没有跑偏。

  /// 预算水位卡：主数字是「剩余日均」，不是「已用百分比」。
  testWidgets('68 assistant budget card', (WidgetTester tester) async {
    await shot(
      tester, '68-assistant-budget-card',
      home: const _CardStage(
        child: BudgetPaceCard(
          messageId: 'shot-budget',
          data: BudgetPaceData(
            monthLabel: '2026年12月',
            budgetCents: 400000,
            spentCents: 297550,
            remainingDays: 12,
            currentPaceCents: 13500,
            dailyAllowanceCents: 8537,
          ),
        ),
      ),
      // 不点「去预算页」那颗按钮：那是整页跳转，会把卡片拍成设置页。
      // 按钮的存在性由 widget 测试守，出图只守卡片本身。
    );
  });

  /// 预算水位卡的超支态：日均消失，改直说超了多少。
  testWidgets('68b assistant budget card over', (WidgetTester tester) async {
    await shot(tester, '68b-assistant-budget-card-over',
        home: const _CardStage(
          child: BudgetPaceCard(
            messageId: 'shot-budget-over',
            data: BudgetPaceData(
              monthLabel: '2026年12月',
              budgetCents: 200000,
              spentCents: 236800,
              remainingDays: 9,
              currentPaceCents: 16914,
            ),
          ),
        ));
  });

  /// 环比对比微图卡：两根条 + 一句账面事实。
  testWidgets('69 assistant compare card', (WidgetTester tester) async {
    await shot(tester, '69-assistant-compare-card',
        home: const _CardStage(
          child: CompareMiniCard(
            messageId: 'shot-compare',
            data: CompareCardData(
              title: '本月 vs 上月',
              currentLabel: '本月',
              previousLabel: '上月',
              currentCents: 297550,
              previousCents: 241000,
            ),
          ),
        ));
  });

  /// 环比对比卡的无基线态：上期没记账，不出百分比。
  testWidgets('69b assistant compare card no base',
      (WidgetTester tester) async {
    await shot(tester, '69b-assistant-compare-card-no-base',
        home: const _CardStage(
          child: CompareMiniCard(
            messageId: 'shot-compare-nobase',
            data: CompareCardData(
              title: '本月 vs 上月',
              currentLabel: '本月',
              previousLabel: '上月',
              currentCents: 297550,
              previousCents: 0,
            ),
          ),
        ));
  });

  /// 分类占比卡：一条堆叠条 + 逐行图例。
  testWidgets('70 assistant share card', (WidgetTester tester) async {
    await shot(tester, '70-assistant-share-card',
        home: const _CardStage(
          child: ShareMiniCard(
            messageId: 'shot-share',
            data: ShareCardData(
              totalCents: 304350,
              rangeLabel: '12月1日 - 12月20日',
              bars: <ShareBarData>[
                ShareBarData(name: '餐饮', cents: 102750, count: 21),
                ShareBarData(name: '居住', cents: 84000, count: 1),
                ShareBarData(name: '购物', cents: 58000, count: 6),
                ShareBarData(name: '交通', cents: 36000, count: 12),
                ShareBarData(name: '其他', cents: 23600, count: 9),
              ],
            ),
          ),
        ));
  });

  /// 整理账单卡：三类可疑一起摆，重复项默认不勾。
  testWidgets('71 assistant cleaning card', (WidgetTester tester) async {
    await shot(tester, '71-assistant-cleaning-card',
        home: _CardStage(
          child: CleaningCard(
            messageId: 'shot-cleaning',
            result: const CleaningScanResult(
              scannedCount: 328,
              candidates: <CleaningCandidate>[
                CleaningCandidate(
                  transactionId: 't-dup',
                  reason: CleaningReason.suspectedDuplicate,
                  occurredAtMs: 1766000000000,
                  amountCents: 2800,
                  isExpense: true,
                  categoryName: '餐饮',
                  note: '午饭',
                  hint: '和 12月18日 那笔一模一样',
                  duplicateOfId: 't-ori',
                ),
                CleaningCandidate(
                  transactionId: 't-nocat',
                  reason: CleaningReason.missingCategory,
                  occurredAtMs: 1765900000000,
                  amountCents: 1600,
                  isExpense: true,
                  note: '打车',
                  hint: '补一个分类就能进统计',
                ),
                CleaningCandidate(
                  transactionId: 't-nonote',
                  reason: CleaningReason.missingNote,
                  occurredAtMs: 1765800000000,
                  amountCents: 12800,
                  isExpense: true,
                  categoryName: '购物',
                  hint: '金额不小，补一句备注以后才好找',
                ),
              ],
            ),
            status: CardActionStatus.pending,
            selection: const <String>{'t-nocat', 't-nonote'},
            categoryFixes: const <String, String>{},
            onToggle: (String _) {},
            onToggleAll: (bool _) {},
            onPickCategory:
                (CleaningCandidate candidate, CategoryModel category) {},
            onApply: () {},
            onCancel: () {},
          ),
        ));
  });

  /// 待记账卡：头部 + 两条草稿行（一条齐、一条缺分类）。
  testWidgets('68c assistant tx draft card', (WidgetTester tester) async {
    await shot(tester, '68c-assistant-tx-draft-card',
        home: _CardStage(
          child: TxDraftCard(
            messageId: 'shot-tx',
            drafts: const <TxDraftItem>[
              TxDraftItem(
                draftId: 'd-1',
                amountCents: 2800,
                isExpense: true,
                categoryId: 'c-food',
                categoryName: '餐饮',
                accountId: 'a-wechat',
                accountName: '微信钱包',
                occurredAtMs: 1766000000000,
                note: '昨天午饭',
              ),
              TxDraftItem(
                draftId: 'd-2',
                amountCents: 1600,
                isExpense: true,
                accountId: 'a-wechat',
                accountName: '微信钱包',
                occurredAtMs: 1766000000000,
                note: '打车',
                confidence: ConfidenceLevel.low,
                hintMessage: '还没归到分类，选一个以后排行才算得准',
              ),
            ],
            status: CardActionStatus.pending,
            // 第二条缺分类：按钮该显示「补全」而不是灰掉的「记下来」。
            onEdit: (TxDraftItem _) {},
            onConfirm: () {},
            onCancel: () {},
            onUndo: () {},
          ),
        ));
  });

  /// 转账卡：两端账户齐、金额空缺，确认按钮显示「补全」。
  testWidgets('68d assistant transfer card', (WidgetTester tester) async {
    await shot(tester, '68d-assistant-transfer-card',
        home: _CardStage(
          child: TransferFlowCard(
            messageId: 'shot-transfer',
            draft: const TransferDraft(
              draftId: 'tr-1',
              amountCents: 0,
              fromAccountId: 'a-wechat',
              fromAccountName: '微信钱包',
              toAccountId: 'a-bank',
              toAccountName: '招商银行',
              occurredAtMs: 1766000000000,
              note: '还信用卡',
            ),
            status: CardActionStatus.pending,
            onEdit: (TransferDraft _) {},
            onConfirm: () {},
            onCancel: () {},
            onUndo: () {},
          ),
        ));
  });

  /// 查账结果卡：一笔主体金额 + 分类小计 + 三行样例。
  testWidgets('68e assistant query card', (WidgetTester tester) async {
    await shot(tester, '68e-assistant-query-card',
        home: _CardStage(
          child: QueryResultCard(
            messageId: 'shot-query',
            summary: const QuerySummary(
              title: '本月支出',
              count: 42,
              expenseCents: 297550,
              incomeCents: 0,
              rangeLabel: '12月1日 - 12月20日',
              topCategories: <QueryTopCategory>[
                QueryTopCategory(name: '餐饮', cents: 102750, count: 21),
                QueryTopCategory(name: '购物', cents: 58000, count: 6),
              ],
              sample: <QuerySampleRow>[
                QuerySampleRow(
                  id: 'q-1',
                  title: '午饭',
                  cents: 2800,
                  isExpense: true,
                  occurredAtMs: 1766000000000,
                ),
                QuerySampleRow(
                  id: 'q-2',
                  title: '打车',
                  cents: 1600,
                  isExpense: true,
                  occurredAtMs: 1765900000000,
                ),
              ],
            ),
            onOpenAll: () {},
          ),
        ));
  });

  /// AI 分析卡：完成态，标题行右侧是刷新按钮 —— 和同排卡片对不齐就是这一行。
  testWidgets('68f assistant insight card', (WidgetTester tester) async {
    await shot(tester, '68f-assistant-insight-card',
        home: _CardStage(
          child: AiInsightCard(
            task: AiTask.analyzeBill,
            status: AiCardStatus.done,
            insight: const AiInsight(
              headline: '这个月花得比上个月多，主要是吃。',
              points: <String>[
                '餐饮 1027.50 元，占了 33%，是最大的一块。',
                '购物 580.00 元，6 笔，平均一笔 96 元。',
              ],
              usedFacts: <String, String>{
                '餐饮': '1027.50',
                '购物': '580.00',
              },
            ),
            onRetry: () {},
          ),
        ));
  });

  /// 浅色主壳：同一套结构在浅色下重看一遍 —— 胶囊是白底 + 0.5 描边，
  /// 强调色换成深蓝 #1D4ED8，中央按钮的白字才够对比（6.26:1）。
  testWidgets('67 home shell light', (WidgetTester tester) async {
    await shot(tester, '67-home-shell-light',
        home: const HomeShell(), light: true);
  });

  /// 切到设置 tab：无 AppBar，34 号页头压在最上面。
  testWidgets('66 home shell settings', (WidgetTester tester) async {
    await shot(tester, '66-home-shell-settings', home: const HomeShell(),
        after: (WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey<String>('home-tab-settings')));
      await _settle(t);
    });
  });

  /// 设置页的「记账默认值」三行（V31）。
  ///
  /// 这一组在「首页」和「云同步」之间，首屏看不到 —— 不滚的话 66 号那张
  /// 拍的还是顶部，等于没验。要看的点：三行右侧的值列宽是否把标题挤成
  /// 两行、未设默认时那句「每次自己选」会不会和标题撞在一起。
  testWidgets('66b home shell settings defaults', (WidgetTester tester) async {
    await shot(tester, '66b-home-shell-settings-defaults',
        home: const HomeShell(), after: (WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey<String>('home-tab-settings')));
      await _settle(t);
      final Finder group = find
          .byKey(const ValueKey<String>('settings-assistant-defaults-group'));
      await t.dragUntilVisible(
        group,
        find.byKey(const ValueKey<String>('settings-body')),
        const Offset(0, -260),
      );
      await _settle(t);
      // 段头滚到视野里只是「建出来了」，还要让它离顶留一点余量，
      // 否则标题会被上方裁掉半行，看着像排版坏了。
      await Scrollable.ensureVisible(
        t.element(group),
        alignment: 0.2,
        duration: Duration.zero,
      );
      await _settle(t);
    });
  });

  /// 把首页某张卡滚进视野再拍。
  ///
  /// 三张节奏卡都在首屏之下，不滚的话 68/69/70 拍出来是同一张首页顶部 ——
  /// 图看着「有内容」，其实一张卡都没验到。alignment 0.12 让卡片上沿
  /// 离顶近一点，页头让出去，卡片自己占满剩下的高度。
  Future<void> scrollToCard(WidgetTester tester, String cardKey) async {
    final Finder card = find.byKey(ValueKey<String>(cardKey));
    // 首页是 ListView，卡片离屏时根本没被建出来 —— 直接 ensureVisible
    // 会拿到 element 为空，报「找不到 widget」，看着像卡片没渲染。
    // 所以先往下拖到它出现，再对齐位置。
    if (card.evaluate().isEmpty) {
      await tester.dragUntilVisible(
        card,
        find.byKey(const ValueKey<String>('dashboard-scroll')),
        const Offset(0, -260),
      );
      await _settle(tester);
    }
    expect(card, findsOneWidget, reason: '找不到 $cardKey，卡片可能被开关收起来了');
    await Scrollable.ensureVisible(
      tester.element(card),
      alignment: 0.12,
      duration: Duration.zero,
    );
    await _settle(tester);
  }

  // ---------------------------------------------------------------- V16 批

  /// 首页构成卡：环形图 + 图例 + 周/月与支出/收入两排切换（V18）。
  ///
  /// 这一张要盯三件事：环带与图例的金额是不是同一份数（一瓣的颜色要能在
  /// 图例里对上）；周/月两档的胶囊有没有等宽（不等宽切档时整排会横跳）；
  /// 环心那个「合计 + 笔数」有没有被扇区压住。
  testWidgets('68 dashboard breakdown', (WidgetTester tester) async {
    await shot(
      tester,
      '68-dashboard-breakdown',
      home: const DashboardScreen(),
      after: (WidgetTester t) async {
        await scrollToCard(t, 'home-breakdown');
      },
    );
  });

  /// 复盘页的构成卡：同一张卡的四档尺度（日 / 周 / 月 / 年）。
  ///
  /// 与首页那张的差别只有「多两档」和边距 —— 如果两张图看起来不像
  /// 同一个 App 的组件，说明组件没真的共用。
  testWidgets('69 analytics breakdown', (WidgetTester tester) async {
    await shot(
      tester,
      '69-analytics-breakdown',
      home: const AnalyticsScreen(),
      after: (WidgetTester t) async {
        await t.drag(
          find.byKey(const ValueKey<String>('analytics-body')),
          const Offset(0, -260),
        );
        await _settle(t);
      },
    );
  });

  /// 首页节奏三卡之三：连续记账（34 号大数字 + 五个里程碑方块）。
  ///
  /// 五个方块里已达成的实心、未达成的虚线框 —— 虚线比浅灰实线更像
  /// 「还空着等你填」，这一张就是看这条有没有画出来。
  testWidgets('70 dashboard streak', (WidgetTester tester) async {
    await shot(
      tester,
      '70-dashboard-streak',
      home: const DashboardScreen(),
      after: (WidgetTester t) async {
        await scrollToCard(t, 'dashboard-streak');
      },
    );
  });

  /// 提示条：一条只有 2 秒寿命的小药丸。
  ///
  /// 它唯一要过的一关就是可读性 —— 白天模式的旧版是「近白字压白底」，
  /// 约 1.07:1，等于看不见。这两张图就是把那条提示按真尺寸摆出来，
  /// 深浅各一张，看字能不能一眼读到、图标与文字有没有对齐。
  testWidgets('71 toast dark', (WidgetTester tester) async {
    await shot(
      tester,
      '71-toast-dark',
      home: const DashboardScreen(),
      after: (WidgetTester t) async {
        AppToast.success(
          t.element(find.byType(DashboardScreen)),
          '已记账 ￥100.00',
        );
        await _settle(t);
      },
    );
  });

  testWidgets('72 toast light', (WidgetTester tester) async {
    await shot(
      tester,
      '72-toast-light',
      home: const DashboardScreen(),
      light: true,
      after: (WidgetTester t) async {
        AppToast.success(
          t.element(find.byType(DashboardScreen)),
          '已记账 ￥100.00',
        );
        await _settle(t);
      },
    );
  });

  testWidgets('73 toast with action light', (WidgetTester tester) async {
    await shot(
      tester,
      '73-toast-action-light',
      home: const DashboardScreen(),
      light: true,
      after: (WidgetTester t) async {
        AppToast.success(
          t.element(find.byType(DashboardScreen)),
          '已删除 1 笔流水',
          actionLabel: '撤销',
          onAction: () {},
        );
        await _settle(t);
      },
    );
  });

  // ------------------------------------------------------------ V35 自动记账

  /// 待确认卡：分类与账户都认出来、金额是符号形。
  ///
  /// 这张卡挂在「聊聊」页顶部，本身不带页面骨架，所以和 68c 一样走 _CardStage。
  /// 要看的点：金额右对齐时和徽标胶囊会不会撞；三颗按钮在 390 宽下是否会
  /// 把中间那颗挤成两行。
  testWidgets('74 auto capture pending card', (WidgetTester tester) async {
    await shot(
      tester,
      '74-auto-capture-pending-card',
      seed: false,
      home: const _CardStage(child: PendingCaptureCard()),
      extraOverrides: _pendingOverrides(_sampleDraft()),
    );
  });

  /// 悬浮框上按了「改详情」之后的同一张卡：右上多一行提醒、卡片本身不变形。
  testWidgets('74b auto capture pending card needs edit',
      (WidgetTester tester) async {
    await shot(
      tester,
      '74b-auto-capture-pending-card-needs-edit',
      seed: false,
      home: const _CardStage(child: PendingCaptureCard()),
      extraOverrides: <Override>[
        ..._pendingOverrides(_sampleDraft()),
        captureNeedsEditProvider.overrideWith(_SeededNeedsEdit.new),
      ],
    );
  });

  /// 320 窄屏：徽标 + 金额 + 三颗按钮全在一行里，这是最容易被挤爆的一档。
  testWidgets('74c auto capture pending card 320', (WidgetTester tester) async {
    await shot(
      tester,
      '74c-auto-capture-pending-card-320',
      size: const Size(320, 640),
      seed: false,
      home: const _CardStage(child: PendingCaptureCard()),
      extraOverrides: _pendingOverrides(_sampleDraft()),
    );
  });

  /// 设置主页那一行入口：右侧状态是「已开启」、绿灯、带箭头。
  ///
  /// 【V36：从整组改成一行】要看的点是这一行在「自动记账」组头下面
  /// 孤零零一张卡时会不会显得空 —— 卡片只有一行，上下边距全靠
  /// SettingsGroupCard 自己的 2/18。
  testWidgets('75 settings auto capture entry', (WidgetTester tester) async {
    await shot(
      tester,
      '75-settings-auto-capture-entry',
      seed: false,
      home: const SettingsScreen(),
      storeSeed: <String, String>{
        AutoCaptureSettingsNotifier.enabledKey: '1',
      },
      extraOverrides: <Override>[
        captureChannelProvider.overrideWithValue(
          _FakeCaptureChannel(
            const CapturePermissionState(
              supported: true,
              serviceEnabled: true,
              serviceConnected: true,
              overlayGranted: true,
            ),
          ),
        ),
      ],
      after: (WidgetTester t) => _scrollToSettingsGroup(
        t,
        'settings-auto-capture-group',
      ),
    );
  });

  /// 二级页：三组卡片（总开关 / 系统权限 / 试跑）+ 一段说明。
  ///
  /// 【为什么要看这一张】权限行现在常驻展示（不再随开关折叠），
  /// 两行的副标题在三态里最长的是「系统设置 → 无障碍 → CC记账」，
  /// 320 上折两行之后行高会不会把右侧状态挤掉，只能靠图看。
  testWidgets('75b auto capture settings screen', (WidgetTester tester) async {
    await shot(
      tester,
      '75b-auto-capture-settings-screen',
      seed: false,
      home: const AutoCaptureSettingsScreen(),
      storeSeed: <String, String>{
        AutoCaptureSettingsNotifier.enabledKey: '1',
      },
      extraOverrides: <Override>[
        captureChannelProvider.overrideWithValue(
          _FakeCaptureChannel(
            const CapturePermissionState(
              supported: true,
              serviceEnabled: true,
              serviceConnected: true,
              overlayGranted: false,
            ),
          ),
        ),
      ],
    );
  });

  /// 模拟捕获弹层：三句样本胶囊 + 输入框 + 「跑一遍」。
  ///
  /// 键盘弹起时整块要上移，所以这一张必须在真机上也能对得上 —— 截图里
  /// 没有软键盘，看的是「不弹键盘时按钮离底边还有多少余量」。
  testWidgets('76 auto capture test sheet', (WidgetTester tester) async {
    await shot(
      tester,
      '76-auto-capture-test-sheet',
      seed: false,
      // 直接挂设置页而不是 HomeShell：底部的悬浮导航栏会压住这一组
      // 最后一行和一整段说明文字，图上看不出「说明写完了没有」。
      home: const AutoCaptureSettingsScreen(),
      storeSeed: <String, String>{
        AutoCaptureSettingsNotifier.enabledKey: '1',
      },
      extraOverrides: <Override>[
        captureChannelProvider.overrideWithValue(
          _FakeCaptureChannel(
            const CapturePermissionState(
              supported: true,
              serviceEnabled: true,
              serviceConnected: true,
              overlayGranted: true,
            ),
          ),
        ),
      ],
      after: (WidgetTester t) async {
        // 【为什么要先滚】V44 在总开关下面插了「只记付款」一整组，试跑组
        // 从第 4 组变成第 6 组，390 高的视口里已经不在屏上了。
        await t.scrollUntilVisible(
          find.byKey(const ValueKey<String>('settings-auto-capture-test')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await _settle(t);
        await t.tap(
          find.byKey(const ValueKey<String>('settings-auto-capture-test')),
        );
        await _settle(t);
      },
    );
  });

  /// 待确认草稿池：收起态一行、展开态每笔一行 + 批量按钮。
  ///
  /// 【为什么出这张】悬浮框 12 秒就收，摊在池子里的草稿是用户唯一
  /// 能回头处理的入口。要看的点是：三行草稿 + 批量按钮在 390 宽下
  /// 会不会把「全部记上」挤到折行，以及收起态那一行字会不会溢出。
  testWidgets('77 auto capture draft pool', (WidgetTester tester) async {
    await shot(
      tester,
      '77-auto-capture-draft-pool',
      seed: false,
      home: const _CardStage(child: CaptureDraftPoolCard()),
      extraOverrides: _poolOverrides(<CaptureDraft>[
        _sampleDraft(),
        _parkedDraft(cents: 12900, note: '蓝牙耳机', at: 1766000300000),
        _parkedDraft(
          cents: 1200,
          note: '楼下便利店',
          at: 1766000600000,
          needsReview: true,
        ),
      ]),
      after: (WidgetTester t) async {
        await t.tap(
          find.byKey(const ValueKey<String>('auto-capture-pool-toggle')),
        );
        await _settle(t);
      },
    );
  });

  /// 底部单选弹层（记账默认值的分类选择）。
  ///
  /// 【为什么单独立一张图】这一层在真机上同时坏过两处：左边把
  /// categories.icon 的稳定字符串键（'restaurant'）当字画出来，以及底板
  /// 用了 65% 透光的 panelDecoration，背后页面的标题直接透上来与弹层行
  /// 叠成一团。两处都只有看图才认得出，测试断言不了「看着不糊」。
  testWidgets('78 settings pick sheet', (WidgetTester tester) async {
    await shot(tester, '78-settings-pick-sheet',
        home: const AssistantDefaultsScreen(), after: (WidgetTester t) async {
      await t.tap(
        find.byKey(
            const ValueKey<String>('assistant-defaults-category-expense')),
      );
      await _settle(t);
    });
  });

  /// 320 窄屏的同一张池子卡：这是「待核」胶囊 + 三颗小动作最容易爆的一档。
  testWidgets('77b auto capture draft pool 320', (WidgetTester tester) async {
    await shot(
      tester,
      '77b-auto-capture-draft-pool-320',
      size: const Size(320, 640),
      seed: false,
      home: const _CardStage(child: CaptureDraftPoolCard()),
      extraOverrides: _poolOverrides(<CaptureDraft>[
        _sampleDraft(),
        _parkedDraft(
          cents: 12900,
          note: '蓝牙耳机',
          at: 1766000300000,
          needsReview: true,
        ),
      ]),
      after: (WidgetTester t) async {
        await t.tap(
          find.byKey(const ValueKey<String>('auto-capture-pool-toggle')),
        );
        await _settle(t);
      },
    );
  });
}

/// 把设置页滚到某个分组，再让它离顶留一点余量。
///
/// 【为什么要单独抽出来】66b 里已经有一次同样的三段式（dragUntilVisible →
/// ensureVisible）。自动记账组在「AI 分析」下面，比默认值组还要往下
/// 一屏多，复用同一套动作才不会再踩「滚到了但标题被裁半行」的坑。
Future<void> _scrollToSettingsGroup(
  WidgetTester tester,
  String groupKey, {
  bool embeddedInShell = false,
}) async {
  if (embeddedInShell) {
    await tester.tap(find.byKey(const ValueKey<String>('home-tab-settings')));
    await _settle(tester);
  }
  final Finder group = find.byKey(ValueKey<String>(groupKey));
  await tester.dragUntilVisible(
    group,
    find.byKey(const ValueKey<String>('settings-body')),
    const Offset(0, -260),
  );
  await _settle(tester);
  // 【V36 改 alignment 0.15 → 0】0.15 会把组头推到屏幕上方外，只在顶部
  // 留下一行上一组的副标题半截 —— 图上看着像排版坏了。0 让组头正好贴住
  // 视口顶，上一组整块滚出屏幕，画面干净。
  await Scrollable.ensureVisible(
    tester.element(group),
    alignment: 0,
    duration: Duration.zero,
  );
  await _settle(tester);
}

/// 截图里那张待确认卡的样本草稿。
///
/// 【为什么金额取 2850】正好是「￥28.50」—— 两位小数、带前导零后的
/// 四位数，是金额栏里最宽的一档，挤不挤得下一眼就看得出。
CaptureDraft _sampleDraft() {
  return const CaptureDraft(
    amountCents: 2850,
    isExpense: true,
    note: '楼下便利店',
    packageName: 'com.tencent.mm',
    rawText: '微信支付 支付成功 ￥28.50 收款方：楼下便利店',
    capturedAtMs: 1766000000000,
    categoryId: 'c-food',
    categoryName: '餐饮',
    accountId: 'a-wechat',
    accountName: '微信钱包',
    confidence: CaptureConfidence.high,
  );
}

/// 池子里那几笔的样本：带分类、账户，金额与备注各自不同。
///
/// 【为什么要造三笔】一张图要同时说明三件事：普通草稿长什么样、
/// 待核的草稿多一个胶囊、以及超过一条时才出现「全部记上」。
CaptureDraft _parkedDraft({
  required int cents,
  required String note,
  required int at,
  bool needsReview = false,
}) {
  return CaptureDraft(
    amountCents: cents,
    isExpense: true,
    note: note,
    packageName: 'com.tencent.mm',
    rawText:
        '支付成功 ￥${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')} $note',
    capturedAtMs: at,
    categoryId: 'c-food',
    categoryName: '餐饮',
    accountId: 'a-wechat',
    accountName: '微信钱包',
    confidence: CaptureConfidence.high,
    status:
        needsReview ? CaptureDraftStatus.needsReview : CaptureDraftStatus.ready,
    // 【理由要和画面自洽】这条草稿分类已经认出来了（餐饮），所以理由
    // 只能写「金额不唯一」；写「没认出分类」会和副标题里的「餐饮」打架。
    pendingReason: needsReview ? '页面里有多个金额，认不准哪个是实付' : null,
  );
}

/// 给草稿池预置若干条。
List<Override> _poolOverrides(List<CaptureDraft> drafts) {
  return <Override>[
    captureDraftPoolProvider.overrideWith(() => _SeededPool(drafts)),
  ];
}

/// 一上来就带着若干条草稿的池子。
///
/// 【为什么不能直接改 state】build 期动 provider 会撞 Riverpod 断言；
/// 种子只能从 override 的 build 里给。
class _SeededPool extends CaptureDraftPoolNotifier {
  _SeededPool(this._seed);

  final List<CaptureDraft> _seed;

  @override
  Future<CaptureDraftPool> build() async {
    CaptureDraftPool pool = CaptureDraftPool.empty;
    for (final CaptureDraft d in _seed) {
      pool = pool.push(d);
    }
    return pool;
  }
}

/// 给卡片预置一条草稿的 override 组合。
List<Override> _pendingOverrides(CaptureDraft draft) {
  return <Override>[
    pendingCaptureProvider.overrideWith(() => _SeededPending(draft))
  ];
}

/// 一上来就带着草稿的 PendingCapture。
///
/// 【为什么不能直接改 state】build 期动 provider 会撞 Riverpod 断言；
/// 种子只能通过 override 提供，这也是测试里唯一干净的入口。
class _SeededPending extends PendingCapture {
  _SeededPending(this._seed);

  final CaptureDraft _seed;

  @override
  CaptureDraft? build() => _seed;
}

/// 一上来就是「等你补分类」状态的 CaptureNeedsEdit。
class _SeededNeedsEdit extends CaptureNeedsEdit {
  @override
  bool build() => true;
}

/// 返回固定权限状态的通道替身。
///
/// 【为什么要替身】截图环境没有原生侧，真实 CaptureChannel 的
/// invokeMapMethod 会挂在「等一个永远不来的回包」上，
/// capturePermissionProvider 就永远停在 loading —— 那一组参数行根本不会出现。
class _FakeCaptureChannel extends CaptureChannel {
  _FakeCaptureChannel(this._state) : super();

  final CapturePermissionState _state;

  @override
  Future<CapturePermissionState> permissionState() async => _state;

  /// 【为什么要给固定值】诊断组读的是原生偏好，截图环境里没有原生侧。
  /// 不给固定值，这一组会停在 loading，出图只能看到三行空白 —— 而它恰恰
  /// 是这一版新增的重点，必须在基线里看清楚。
  @override
  Future<CaptureDiagnostics> diagnostics() async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    return CaptureDiagnostics(
      available: true,
      enabled: true,
      serviceEnabled: _state.serviceEnabled,
      serviceConnected: _state.serviceConnected,
      overlayGranted: _state.overlayGranted,
      overlayShowing: _state.overlayGranted,
      pendingCount: 2,
      lastEmitAtMs: now - 3 * 60 * 1000,
      lastEmitText: '支付成功 ￥17.50',
      lastOverlayAtMs: now - 3 * 60 * 1000,
      lastOverlayOk: _state.overlayGranted,
      lastOverlayReason: _state.overlayGranted ? '' : 'no_overlay_permission',
      lastShowAtMs: _state.overlayGranted ? now - 3 * 60 * 1000 : 0,
    );
  }
}

/// 单张卡片的出图宿主。
///
/// 四张二期卡片都是「挂在消息气泡下面的卡片」，本身不带页面骨架；直接塞进
/// MaterialApp 会贴到屏幕左上角、还少一层底色，看着像坏掉。这里给一层最小
/// 页面：顶部留白 + 左右 16（和真实消息流的 padding 一致）+ 顶部对齐。
/// 只做这件事，不加任何装饰 —— 出图要看的是卡片本身。
class _CardStage extends StatelessWidget {
  const _CardStage({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
          child: Align(alignment: Alignment.topCenter, child: child),
        ),
      ),
    );
  }
}

import 'package:sqflite/sqflite.dart';

import '../../logs/data/models/operation_log_model.dart';
import '../../logs/data/operation_log_text.dart';
import '../../logs/data/operation_log_dao.dart';
import '../../transactions/data/account_dao.dart';
import '../../transactions/data/category_dao.dart';
import '../../transactions/data/models/account_model.dart';
import '../../transactions/data/models/category_model.dart';
import '../../transactions/data/models/transaction_model.dart';
import '../../transactions/data/transaction_dao.dart';
import '../../projects/data/models/project_model.dart';
import '../../projects/data/project_dao.dart';
import '../../budget/data/models/budget_models.dart';

/// 示例账本（V14 / P2-3）。
///
/// 【为什么要有这个东西】新装的人打开首页是一片空，他不知道这个 App
/// 「记满一个月之后长什么样」—— 图表、排行、预算环、项目回本全是空的。
/// 光看空态看不出价值，于是他会关掉去用别的。载一份可以一键撤掉的
/// 演示数据，比写十屏引导文案有用。
///
/// 【为什么不是「新建账本时自动塞」】自动塞的演示数据会被当真账：有人
/// 记了三天才发现多了 33 笔不是自己的，第一反应是不信任这个 App。
/// 必须是用户自己点的，而且点完要能一键还原。
///
/// 【为什么写死在代码里而不是打包一个 json】33 笔数据不到 200 行，
/// 写死在代码里就不用处理「资源文件缺失 / 解析失败 / 版本不匹配」三种
/// 失败路径。这份数据本来也不会变。
class SampleLedger {
  const SampleLedger._();

  /// 示例项目固定用这两个 id：移除时要靠它们精确找回，
  /// 不能靠「名字叫『夜市摊位』」去猜 —— 用户可能自己建了个同名的。
  static const String projectAId = 'sample-project-night-market';
  static const String projectBId = 'sample-project-online-shop';

  /// 示例预算额度（分）。移除时只有这个数额没被改过才删，
  /// 用户自己调过的额度不碰。
  static const int sampleBudgetCents = 300000;

  /// 载入一份示例账本。
  ///
  /// 已经载过就直接返回上次的规模（不重复插）：用户点两下不该得到
  /// 66 笔。判断依据是 [TransactionSource.sample] 的条数。
  static Future<SampleLedgerResult> load({
    required Database database,
    int? nowMs,
  }) async {
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final TransactionDao transactions = TransactionDao(database: database);
    final int existing =
        await transactions.countBySource(TransactionSource.sample);
    if (existing > 0) {
      return SampleLedgerResult(
        transactions: existing,
        projects: 0,
        alreadyLoaded: true,
      );
    }

    final List<AccountModel> accounts =
        await AccountDao(database: database).getActive();
    if (accounts.isEmpty) {
      throw StateError('还没有可用账户：先建一个账户再载入示例');
    }

    final Map<String, CategoryModel> categories = await _ensureCategories(
      database,
    );
    final List<ProjectModel> projects = await _ensureProjects(database, now);

    final List<_SampleRow> rows = _rows(now);
    for (int i = 0; i < rows.length; i++) {
      final _SampleRow row = rows[i];
      final CategoryModel? category = categories[row.categoryName];
      final AccountModel account = accounts[i % accounts.length];
      final ProjectModel? project =
          row.projectIndex == null ? null : projects[row.projectIndex!];
      await transactions.insertTransaction(
        TransactionModel.createFromCents(
          amountCents: row.amountCents,
          type: row.type,
          categoryId: category?.id,
          accountId: account.id,
          projectId: project?.id,
          date: row.dateMs,
          note: row.note,
          sourceType: TransactionSource.sample,
          nowMs: now,
        ),
        // 33 笔逐条写日志会把日志页冲掉；载完写一条汇总。
        writeLog: false,
      );
    }

    await _ensureBudget(database, now);

    await OperationLogDao(database: database).write(
      OperationLogModel.create(
        action: OperationAction.sampleLoad,
        targetType: OperationTarget.transaction,
        summary: OperationLogText.sampleLoaded(
          count: rows.length,
          projectCount: projects.length,
        ),
        detail: OperationLogText.encodeDetail(<String, Object?>{
          'count': rows.length,
          'projects': projects.length,
        }),
        nowMs: now,
      ),
    );

    return SampleLedgerResult(
      transactions: rows.length,
      projects: projects.length,
      alreadyLoaded: false,
    );
  }

  /// 移除示例账本，返回删掉的流水笔数。
  ///
  /// 走 [TransactionDao.deleteTransactions] 而不是直接 DELETE：
  /// 那 33 笔已经把账户余额改过了，绕过它删行会留下「钱花了但账没了」
  /// 的账户 —— 用户看到余额少了三千，找不到任何一笔流水解释它。
  static Future<int> clear({
    required Database database,
    int? nowMs,
  }) async {
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final TransactionDao transactions = TransactionDao(database: database);
    final List<String> ids =
        await transactions.getIdsBySource(TransactionSource.sample);
    if (ids.isEmpty) {
      await _deleteProjects(database);
      // 【V36 补漏】流水已经不在、但示例预算还在，是这个函数最容易漏的一条路：
      // 用户先手动删掉示例流水，再来点「移除示例账本」，此时 ids 为空、直接
      // return 就把当月那份示例预算留在了库里 —— 首页预算环继续显示一个
      // 谁也没设过的额度。预算清理与流水无关，两条路都要走。
      await _deleteBudget(database, now);
      return 0;
    }
    final int removed = await transactions.deleteTransactions(
      ids,
      logAction: OperationAction.sampleClear,
      logSummary: OperationLogText.sampleCleared(ids.length),
    );
    await _deleteProjects(database);
    await _deleteBudget(database, now);
    return removed;
  }

  /// 示例数据现在有多少笔（设置页那行「已载入 N 笔」用）。
  static Future<int> count({required Database database}) {
    return TransactionDao(database: database)
        .countBySource(TransactionSource.sample);
  }

  // -------------------------------------------------------------- 内部

  static Future<void> _deleteProjects(Database database) async {
    final ProjectDao projects = ProjectDao(database: database);
    for (final String id in <String>[projectAId, projectBId]) {
      final ProjectModel? project = await projects.getById(id);
      if (project != null) await projects.delete(id);
    }
  }

  static Future<void> _ensureBudget(Database database, int now) async {
    final String month = BudgetMonthModel.monthKeyOf(
      DateTime.fromMillisecondsSinceEpoch(now),
    );
    final _BudgetWriter dao = _BudgetWriter(database);
    // 用户已经设过这个月的预算就不动它：示例是用来演示的，
    // 覆盖掉真实额度会让他月底对不上账。
    if (await dao.exists(month)) return;
    await dao.insert(
      BudgetMonthModel(
        month: month,
        limitCents: sampleBudgetCents,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  static Future<void> _deleteBudget(Database database, int now) async {
    final String month = BudgetMonthModel.monthKeyOf(
      DateTime.fromMillisecondsSinceEpoch(now),
    );
    final _BudgetWriter dao = _BudgetWriter(database);
    final BudgetMonthModel? current = await dao.get(month);
    if (current == null) return;
    if (current.limitCents != sampleBudgetCents) return;
    await dao.delete(month);
  }

  /// 分类按名字对齐种子分类；缺哪个补哪个（用户可能删过「通讯」）。
  static Future<Map<String, CategoryModel>> _ensureCategories(
    Database database,
  ) async {
    final CategoryDao dao = CategoryDao(database: database);
    final List<CategoryModel> all = await dao.getAll();
    final Map<String, CategoryModel> byName = <String, CategoryModel>{
      for (final CategoryModel c in all) c.name: c,
    };
    for (final _SampleCategory seed in _categorySeeds) {
      if (byName.containsKey(seed.name)) continue;
      final CategoryModel created = CategoryModel.create(
        name: seed.name,
        type: seed.type,
        icon: seed.icon,
        sortOrder: seed.sortOrder,
      );
      await dao.insert(created);
      byName[seed.name] = created;
    }
    return byName;
  }

  static Future<List<ProjectModel>> _ensureProjects(
    Database database,
    int now,
  ) async {
    final ProjectDao dao = ProjectDao(database: database);
    final List<ProjectModel> out = <ProjectModel>[];
    final List<ProjectModel> wanted = <ProjectModel>[
      ProjectModel.create(
        id: projectAId,
        name: '夜市摊位',
        initialInvestment: 1800,
        budget: 600,
        profitTarget: 1200,
        nowMs: now,
      ),
      ProjectModel.create(
        id: projectBId,
        name: '网店副业',
        initialInvestment: 3000,
        budget: 1500,
        profitTarget: 2000,
        breakEvenBasis: BreakEvenBasis.cumulative,
        nowMs: now,
      ),
    ];
    for (final ProjectModel project in wanted) {
      final ProjectModel? existing = await dao.getById(project.id);
      if (existing == null) await dao.insert(project);
      out.add(existing ?? project);
    }
    return out;
  }

  /// 33 笔：最近三个月各 10 笔日常 + 本月 3 笔项目流水。
  ///
  /// 日期只用到 1~28 号：2 月没有 30 号，写死 30 会在某些月份抛
  /// DateTime 越界（Dart 会自动进位到 3 月，数据就跑到别的月去了）。
  static List<_SampleRow> _rows(int now) {
    final DateTime today = DateTime.fromMillisecondsSinceEpoch(now);
    final List<_SampleRow> out = <_SampleRow>[];
    for (int back = 2; back >= 0; back--) {
      final int year = DateTime(today.year, today.month - back).year;
      final int month = DateTime(today.year, today.month - back).month;
      for (final _SampleTemplate t in _templates) {
        out.add(
          _SampleRow(
            year: year,
            month: month,
            day: t.day,
            type: t.type,
            categoryName: t.categoryName,
            amountCents: t.amountCents,
            note: t.note,
          ),
        );
      }
    }
    // 本月额外的项目流水：让「项目」页一打开就有回本进度可看。
    for (final _SampleTemplate t in _projectTemplates) {
      out.add(
        _SampleRow(
          year: today.year,
          month: today.month,
          day: t.day,
          type: t.type,
          categoryName: t.categoryName,
          amountCents: t.amountCents,
          note: t.note,
          projectIndex: t.projectIndex,
        ),
      );
    }
    return out;
  }
}

/// 载入结果。已经载过时 [alreadyLoaded] 为 true，界面据此换一句提示。
class SampleLedgerResult {
  const SampleLedgerResult({
    required this.transactions,
    required this.projects,
    required this.alreadyLoaded,
  });

  final int transactions;
  final int projects;
  final bool alreadyLoaded;
}

class _SampleRow {
  const _SampleRow({
    required this.year,
    required this.month,
    required this.day,
    required this.type,
    required this.categoryName,
    required this.amountCents,
    required this.note,
    this.projectIndex,
  });

  final int year;
  final int month;
  final int day;
  final TransactionType type;
  final String categoryName;
  final int amountCents;
  final String note;
  final int? projectIndex;

  int get dateMs => DateTime(year, month, day, 12, 30).millisecondsSinceEpoch;
}

class _SampleTemplate {
  const _SampleTemplate(
    this.day,
    this.type,
    this.categoryName,
    this.amountCents,
    this.note, {
    this.projectIndex,
  });

  final int day;
  final TransactionType type;
  final String categoryName;
  final int amountCents;
  final String note;
  final int? projectIndex;
}

class _SampleCategory {
  const _SampleCategory(this.name, this.type, this.icon, this.sortOrder);

  final String name;
  final CategoryType type;
  final String icon;
  final int sortOrder;
}

const List<_SampleCategory> _categorySeeds = <_SampleCategory>[
  _SampleCategory('餐饮', CategoryType.expense, 'restaurant', 10),
  _SampleCategory('交通', CategoryType.expense, 'commute', 20),
  _SampleCategory('购物', CategoryType.expense, 'shopping', 30),
  _SampleCategory('居住', CategoryType.expense, 'home', 40),
  _SampleCategory('娱乐', CategoryType.expense, 'entertainment', 50),
  _SampleCategory('通讯', CategoryType.expense, 'phone', 70),
  _SampleCategory('其他支出', CategoryType.expense, 'more', 90),
  _SampleCategory('进货/材料', CategoryType.expense, 'inventory', 80),
  _SampleCategory('摊位费', CategoryType.expense, 'booth', 81),
  _SampleCategory('工资', CategoryType.income, 'salary', 10),
  _SampleCategory('销售收入', CategoryType.income, 'sales', 30),
];

/// 每个月都有的十笔日常。
const List<_SampleTemplate> _templates = <_SampleTemplate>[
  _SampleTemplate(2, TransactionType.expense, '餐饮', 2800, '早饭和午饭'),
  _SampleTemplate(3, TransactionType.expense, '交通', 600, '地铁'),
  _SampleTemplate(5, TransactionType.expense, '购物', 8900, '日用品'),
  _SampleTemplate(6, TransactionType.expense, '居住', 150000, '房租'),
  _SampleTemplate(8, TransactionType.expense, '通讯', 5900, '话费'),
  _SampleTemplate(9, TransactionType.income, '工资', 850000, '本月工资'),
  _SampleTemplate(12, TransactionType.expense, '娱乐', 4200, '看场电影'),
  _SampleTemplate(15, TransactionType.expense, '餐饮', 3600, '外卖'),
  _SampleTemplate(20, TransactionType.expense, '其他支出', 1200, '杂项'),
  _SampleTemplate(24, TransactionType.expense, '交通', 1500, '打车'),
];

/// 只在最近一个月出现的项目流水。
const List<_SampleTemplate> _projectTemplates = <_SampleTemplate>[
  _SampleTemplate(
    18,
    TransactionType.income,
    '销售收入',
    26000,
    '摆摊收入',
    projectIndex: 0,
  ),
  _SampleTemplate(
    18,
    TransactionType.expense,
    '进货/材料',
    9000,
    '进了一批货',
    projectIndex: 0,
  ),
  _SampleTemplate(
    21,
    TransactionType.expense,
    '摊位费',
    3000,
    '市集摊位',
    projectIndex: 1,
  ),
];

/// 只碰 budget_months 一行的极简写入器。
///
/// 【为什么不直接用 BudgetDao】它的 [BudgetDao.setMonthLimit] 会写一条
/// 「设了 2026-12 的本月总额度 ￥3000」日志 —— 示例账本不该在日志里
/// 留下一句像是用户自己设的话。示例预算连带载入、连带撤掉，不留痕。
class _BudgetWriter {
  _BudgetWriter(this._db);

  final Database _db;

  Future<bool> exists(String month) async {
    final rows = await _db.query(
      'budget_months',
      columns: <String>['month'],
      where: 'month = ?',
      whereArgs: <Object?>[month],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<BudgetMonthModel?> get(String month) async {
    final rows = await _db.query(
      'budget_months',
      where: 'month = ?',
      whereArgs: <Object?>[month],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return BudgetMonthModel.fromMap(rows.first);
  }

  Future<void> insert(BudgetMonthModel model) async {
    await _db.insert(
      'budget_months',
      model.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> delete(String month) async {
    await _db.delete(
      'budget_months',
      where: 'month = ?',
      whereArgs: <Object?>[month],
    );
  }
}

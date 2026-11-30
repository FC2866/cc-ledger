import 'package:sqflite/sqflite.dart';

import '../database/app_database.dart';
import '../../features/projects/data/models/project_model.dart';
import '../../features/projects/data/project_dao.dart';
import '../../features/transactions/data/account_dao.dart';
import '../../features/transactions/data/category_dao.dart';
import '../../features/transactions/data/models/account_model.dart';
import '../../features/transactions/data/models/category_model.dart';
import '../../features/transactions/data/models/transaction_model.dart';
import '../../features/transactions/data/transaction_dao.dart';
import 'csv_importer.dart';

/// 把 CSV 行落到库里（V10 二）。
///
/// 【为什么分「预检」和「执行」两步】导入是少数几个用户看不见结果就能
/// 改掉几百条数据的操作。先把「能导入多少、哪些行有问题、有几笔像重复」
/// 摊开给他看，再让他按确认键 —— 这一步的成本是几十毫秒，换掉的是
/// 「点完发现多了一千条垃圾，只能靠回滚快照」的整个事故。
///
/// 【为什么不做整批大事务】[TransactionDao.insertTransaction] 自带事务，
/// 每条流水的写入与余额变更已经原子。整批再包一层反而做不到 —— sqflite
/// 不支持嵌套事务。取舍是「逐条原子 + 坏行单独记账」，因为导入的对象是
/// 用户从 Excel 里拖出来的表，一行日期写错不该让另外 799 行也进不来。
class CsvImportService {
  CsvImportService({
    Database? database,
    TransactionDao? transactions,
    AccountDao? accounts,
    CategoryDao? categories,
    ProjectDao? projects,
  })  : _db = database,
        _transactions = transactions ?? TransactionDao(database: database),
        _accounts = accounts ?? AccountDao(database: database),
        _categories = categories ?? CategoryDao(database: database),
        _projects = projects ?? ProjectDao(database: database);

  final Database? _db;
  final TransactionDao _transactions;
  final AccountDao _accounts;
  final CategoryDao _categories;
  final ProjectDao _projects;

  Database get _database => _db ?? AppDatabase.instance.db;

  /// 预检：读文本、认名字、查重复，产出一份「按下去会发生什么」。
  ///
  /// 不写库。可以反复调用 —— 用户改一遍文件再预检一次。
  Future<CsvImportPlan> plan(
    String csvText, {
    bool createMissingCategories = true,
  }) async {
    final CsvParseResult parsed = CsvImporter.parse(csvText);
    final List<CsvRowIssue> issues = <CsvRowIssue>[...parsed.issues];

    final List<AccountModel> accounts = await _accounts.getAll();
    final List<CategoryModel> categories = await _categories.getAll();
    final List<ProjectModel> projects = await _projects.getAll();

    final Map<String, String> accountByName = <String, String>{};
    for (final AccountModel a in accounts) {
      accountByName.putIfAbsent(a.name, () => a.id);
    }
    final Map<String, String> categoryByName = <String, String>{};
    final Map<String, CategoryModel> categoryModelByName =
        <String, CategoryModel>{};
    for (final CategoryModel c in categories) {
      categoryByName.putIfAbsent(c.name, () => c.id);
      categoryModelByName.putIfAbsent(c.name, () => c);
    }
    final Map<String, String> projectByName = <String, String>{};
    for (final ProjectModel p in projects) {
      projectByName.putIfAbsent(p.name, () => p.id);
    }

    final Set<String> existing = await _existingFingerprints();
    final Map<String, CategoryType> pendingCategories =
        <String, CategoryType>{};
    final List<CsvImportPlanItem> ready = <CsvImportPlanItem>[];
    int duplicates = 0;

    for (final CsvImportRow row in parsed.rows) {
      String? accountId;
      if (row.accountName != null) {
        accountId = accountByName[row.accountName];
        if (accountId == null) {
          issues.add(CsvRowIssue(
            record: row.record,
            message: '账户「${row.accountName}」不存在，这一行先跳过',
          ));
          continue;
        }
      }
      if (row.type != TransactionType.transfer && accountId == null) {
        issues.add(CsvRowIssue(
          record: row.record,
          message: '没写账户，收支必须落在一个账户上',
        ));
        continue;
      }

      String? targetAccountId;
      if (row.type == TransactionType.transfer) {
        if (row.targetAccountName == null) {
          issues.add(CsvRowIssue(
            record: row.record,
            message: '转账要写清转入账户',
          ));
          continue;
        }
        targetAccountId = accountByName[row.targetAccountName];
        if (targetAccountId == null) {
          issues.add(CsvRowIssue(
            record: row.record,
            message: '转入账户「${row.targetAccountName}」不存在',
          ));
          continue;
        }
        if (targetAccountId == accountId) {
          issues.add(CsvRowIssue(
            record: row.record,
            message: '转出与转入是同一个账户，转了等于没转',
          ));
          continue;
        }
      }

      String? categoryId;
      if (row.categoryName != null) {
        final String categoryName = row.categoryName!;
        final CategoryType need = row.type == TransactionType.income
            ? CategoryType.income
            : CategoryType.expense;
        final CategoryModel? existingCategory =
            categoryModelByName[categoryName];
        if (existingCategory == null) {
          if (createMissingCategories) {
            pendingCategories[categoryName] = need;
          } else {
            issues.add(CsvRowIssue(
              record: row.record,
              message: '分类「$categoryName」不存在，按未分类导入',
            ));
          }
        } else if (existingCategory.type != need) {
          // 同名但收支方向相反：直接挂上去会让一笔支出落进收入分类，
          // 月度收支两条线同时错位。宁可当未分类，也不替用户改性质。
          final String kindWord =
              existingCategory.type == CategoryType.income ? '收入' : '支出';
          issues.add(CsvRowIssue(
            record: row.record,
            message: '分类「$categoryName」是$kindWord 分类，和这一行的类型对不上，按未分类导入',
          ));
        } else {
          categoryId = existingCategory.id;
        }
      }

      String? projectId;
      if (row.projectName != null) {
        projectId = projectByName[row.projectName];
        if (projectId == null) {
          issues.add(CsvRowIssue(
            record: row.record,
            message: '项目「${row.projectName}」不存在，按个人日常导入',
          ));
        }
      }

      final String fingerprint = _fingerprint(
        dateMs: row.dateMs,
        amountCents: row.amountCents,
        type: row.type,
        accountId: accountId,
        note: row.note,
      );
      if (existing.contains(fingerprint)) {
        duplicates++;
        issues.add(CsvRowIssue(
          record: row.record,
          message: '和库里已有的一笔完全一样（同日、同额、同账户、同备注），跳过',
        ));
        continue;
      }
      existing.add(fingerprint);

      ready.add(
        CsvImportPlanItem(
          row: row,
          accountId: accountId,
          targetAccountId: targetAccountId,
          categoryId: categoryId,
          categoryName: categoryId == null ? row.categoryName : null,
          projectId: projectId,
        ),
      );
    }

    return CsvImportPlan(
      items: ready,
      issues: issues,
      pendingCategories: pendingCategories,
      duplicates: duplicates,
      totalRecords: parsed.total,
    );
  }

  /// 执行：先补上缺的分类，再逐条插入流水。
  ///
  /// 返回真实结果 —— 预检说 12 条、实际只成功 11 条时必须如实报 11，
  /// 不能拿计划数字糊过去。
  Future<CsvImportResult> execute(CsvImportPlan plan) async {
    final Map<String, String> created = <String, String>{};
    for (final MapEntry<String, CategoryType> entry
        in plan.pendingCategories.entries) {
      final CategoryModel category = CategoryModel.create(
        name: entry.key,
        type: entry.value,
      );
      await _categories.insert(category);
      created[entry.key] = category.id;
    }

    int imported = 0;
    int expenseCents = 0;
    int incomeCents = 0;
    final List<CsvRowIssue> failed = <CsvRowIssue>[];
    // 收集真正写进去的 id：导入完成后的「只看这几笔」靠它精确定位。
    // 用 List 而不是 Set —— 插入顺序就是 CSV 行序，核对时按行序看更顺。
    final List<String> importedIds = <String>[];
    for (final CsvImportPlanItem item in plan.items) {
      final String? categoryId = item.categoryId ?? created[item.categoryName];
      try {
        final TransactionModel created = TransactionModel.createFromCents(
          amountCents: item.row.amountCents,
          type: item.row.type,
          categoryId: categoryId,
          accountId: item.accountId,
          targetAccountId: item.targetAccountId,
          projectId: item.projectId,
          date: item.row.dateMs,
          note: item.row.note,
          tags: item.row.tags,
          sourceType: item.row.sourceType,
        );
        await _transactions.insertTransaction(
          created,
          // 逐笔不写日志：500 笔会写下 500 条「记了一笔」，把日志页半年份
          // 的内容一次冲掉。整批结束后补一条汇总（见下面 writeImportLog）。
          writeLog: false,
        );
        importedIds.add(created.id);
        imported++;
        switch (item.row.type) {
          case TransactionType.expense:
            expenseCents += item.row.amountCents;
          case TransactionType.income:
            incomeCents += item.row.amountCents;
          case TransactionType.transfer:
            break;
        }
      } catch (error) {
        failed.add(
          CsvRowIssue(
            record: item.row.record,
            message: '写入失败：$error',
          ),
        );
      }
    }

    // 汇总日志放在循环之后、且不计入失败：导入是「一次动作」，日志页该
    // 看到一行「导入了 12 笔 · 支出 ￥350」。一行都没进来时不写 —— 空操作
    // 不该在日志里留痕。
    await _transactions.writeImportLog(
      count: imported,
      expenseCents: expenseCents,
      incomeCents: incomeCents,
      createdCategories: created.length,
      failed: failed.length,
    );

    return CsvImportResult(
      imported: imported,
      createdCategories: created.length,
      failed: failed,
      importedIds: List<String>.unmodifiable(importedIds),
    );
  }

  /// 库里已有的「同日 + 同额 + 同类型 + 同账户 + 同备注」指纹。
  ///
  /// 只取最近两年：一张表反复导入通常发生在「刚记完就想再导一遍」，
  /// 两年前的同额同备注几乎不可能真是同一笔，而全表扫在万条量级上
  /// 会让预检卡住。
  Future<Set<String>> _existingFingerprints() async {
    final int since = DateTime.now()
        .subtract(const Duration(days: 730))
        .millisecondsSinceEpoch;
    final List<Map<String, Object?>> rows = await _database.query(
      'transactions',
      columns: <String>['date', 'amount', 'type', 'account_id', 'note'],
      where: 'date >= ?',
      whereArgs: <Object?>[since],
    );
    return <String>{
      for (final Map<String, Object?> row in rows)
        _fingerprint(
          dateMs: (row['date'] as num).toInt(),
          amountCents: (row['amount'] as num).toInt(),
          type: TransactionType.fromValue(row['type']! as String),
          accountId: row['account_id'] as String?,
          note: row['note'] as String?,
        ),
    };
  }

  /// 指纹按「同一分钟内、同额、同账户、同备注」判定重复。
  ///
  /// 不比到秒：Excel 里那列时间是分钟，来回一趟必然对不齐秒。
  static String _fingerprint({
    required int dateMs,
    required int amountCents,
    required TransactionType type,
    required String? accountId,
    required String? note,
  }) {
    final int minute = dateMs ~/ 60000;
    return <String>[
      minute.toString(),
      amountCents.toString(),
      type.value,
      accountId ?? '',
      (note ?? '').trim(),
    ].join('|');
  }
}

/// 预检里一条「按下去就会写进去」的流水。
class CsvImportPlanItem {
  const CsvImportPlanItem({
    required this.row,
    this.accountId,
    this.targetAccountId,
    this.categoryId,
    this.categoryName,
    this.projectId,
  });

  final CsvImportRow row;
  final String? accountId;
  final String? targetAccountId;
  final String? categoryId;

  /// 需要现建的分类名（[categoryId] 为空时才有值）。
  final String? categoryName;
  final String? projectId;
}

/// 预检结果。
class CsvImportPlan {
  const CsvImportPlan({
    required this.items,
    required this.issues,
    required this.pendingCategories,
    required this.duplicates,
    required this.totalRecords,
  });

  final List<CsvImportPlanItem> items;
  final List<CsvRowIssue> issues;
  final Map<String, CategoryType> pendingCategories;
  final int duplicates;
  final int totalRecords;

  int get importable => items.length;
  bool get hasWork => items.isNotEmpty;

  /// 能导入的合计金额（分）。只算收支，转账两头都是自己的钱。
  int get incomeCents => items
      .where((CsvImportPlanItem i) => i.row.type == TransactionType.income)
      .fold<int>(0, (int sum, CsvImportPlanItem i) => sum + i.row.amountCents);

  int get expenseCents => items
      .where((CsvImportPlanItem i) => i.row.type == TransactionType.expense)
      .fold<int>(0, (int sum, CsvImportPlanItem i) => sum + i.row.amountCents);
}

/// 执行结果。
class CsvImportResult {
  const CsvImportResult({
    required this.imported,
    required this.createdCategories,
    required this.failed,
    this.importedIds = const <String>[],
  });

  final int imported;
  final int createdCategories;
  final List<CsvRowIssue> failed;

  /// 真正写进库的流水 id，按 CSV 行序排列（V22 L8）。
  ///
  /// 用于导入完成后「只看这几笔」—— 条数与 [imported] 必须一致，
  /// 断言这一点比断言「导入了 12 笔」有力：后者在漏收集时也是 12。
  final List<String> importedIds;
}

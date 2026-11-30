import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../app_version.dart';
import '../database/app_database.dart';
import '../database/ddl.dart';

/// 备份包格式错误 / 版本不兼容时抛出。
class BackupFormatException implements Exception {
  const BackupFormatException(this.message);

  final String message;

  @override
  String toString() => 'BackupFormatException: $message';
}

/// 导入结果。
class ImportSummary {
  const ImportSummary({
    required this.accounts,
    required this.categories,
    required this.projects,
    required this.transactions,
    required this.cleared,
    // 两张预算表是 v10 才进包的。给默认值，是为了让「四张表时代」的
    // 调用点（以及外部按旧签名构造的地方）继续编译：少写的计数按 0 算。
    this.budgetMonths = 0,
    this.categoryBudgets = 0,
    // 三张「配置类」表是 format_version 2 才进包的。
    this.templates = 0,
    this.recurringPlans = 0,
    this.recurringDrafts = 0,
    this.sourceFormatVersion = BackupDataEngine.formatVersion,
  });

  final int accounts;
  final int categories;
  final int projects;
  final int transactions;

  /// 月度总预算行数（v10 起）。
  final int budgetMonths;

  /// 分类预算行数（v10 起）。
  final int categoryBudgets;

  /// 快捷模板行数（格式 v2 起）。
  final int templates;

  /// 周期账单计划行数（格式 v2 起）。
  final int recurringPlans;

  /// 待确认草稿行数（格式 v2 起）。
  final int recurringDrafts;

  /// 导入前是否清空了现有数据。
  final bool cleared;

  /// 这份备份当初是按哪个格式版本导出的。
  ///
  /// 小于 [BackupDataEngine.formatVersion] 说明它是旧包：模板与周期账单那三块在包里
  /// **不存在**（不是空，是没有这个键）。界面必须把这件事明确说出来，
  /// 否则用户以为「恢复成功 = 全都回来了」。
  final int sourceFormatVersion;

  /// 这份备份里缺了哪些「新版才有」的表。
  bool get isLegacy => sourceFormatVersion < BackupDataEngine.formatVersion;

  int get total =>
      accounts +
      categories +
      projects +
      budgetMonths +
      categoryBudgets +
      templates +
      recurringPlans +
      recurringDrafts +
      transactions;

  @override
  String toString() =>
      'ImportSummary(accounts: $accounts, categories: $categories, '
      'projects: $projects, budgetMonths: $budgetMonths, '
      'categoryBudgets: $categoryBudgets, templates: $templates, '
      'recurringPlans: $recurringPlans, recurringDrafts: $recurringDrafts, '
      'transactions: $transactions, cleared: $cleared)';
}

/// 往返自检结果。
///
/// 「导出成功」只证明写文件没报错，不证明**包里的东西等于库里的东西**。
/// 白名单漏一列时导出照样成功，恢复时才悄悄丢数据 —— 这类 bug 在
/// 真出事之前不会有任何征兆，所以需要一个能主动跑的检查。
class BackupRoundTripReport {
  const BackupRoundTripReport({
    required this.records,
    required this.issues,
  });

  /// 包里的总记录数。
  final int records;

  /// 发现的问题，空表示导出内容与库内容逐列一致。
  final List<String> issues;

  bool get ok => issues.isEmpty;

  @override
  String toString() => ok
      ? 'BackupRoundTripReport(ok, $records 条)'
      : 'BackupRoundTripReport(${issues.length} 个问题: $issues)';
}

/// 导出结果。
class ExportPayload {
  const ExportPayload({required this.json, required this.recordCount});

  /// 格式化后的 JSON 字符串（2 空格缩进，方便人眼核对与 diff）。
  final String json;

  /// 四张表的记录总数。
  final int recordCount;

  Map<String, Object?> toMap() => jsonDecode(json) as Map<String, Object?>;
}

/// JSON 灾备引擎（指令 12）。
///
/// 导出/导入的是**明细**而不是 SQLite 文件本身。两个理由：
/// 1. 二进制文件换版本就没法读（schema 一变全废），JSON 至少还能人工救；
/// 2. 数据库文件可能正被连接持有，热拷贝会得到撕裂的文件。
///
/// 格式（v1）：
/// ```json
/// {
///   "header": {
///     "format": "ledger-backup",
///     "format_version": 1,
///     "schema_version": 1,
///     "app_version": "<kAppVersion 的值>",
///     "export_timestamp": 1732800000000,
///     "record_count": 42,
///     "tables": ["accounts", "categories", "projects", "transactions"]
///   },
///   "data": { "accounts": [...], "categories": [...], "projects": [...], "transactions": [...] }
/// }
/// ```
///
/// [formatVersion] 与 [kDatabaseVersion] 分开：备份格式可能为了加字段而升级，
/// 而数据库 schema 没动 —— 混成一个版本号会让「备份能读但库不用迁移」
/// 这种正常情况变成报错。
class BackupDataEngine {
  BackupDataEngine({Database? database, this.appVersion = kAppVersion})
      : _injected = database;

  final Database? _injected;

  /// 写进 header 的 App 版本，方便事后确认「这份备份是哪个版本吐的」。
  final String appVersion;

  Database get _db => _injected ?? AppDatabase.instance.db;

  /// 备份格式版本。与数据库 schema 版本无关。
  ///
  /// 【历史】v10 把包里的表从四张扩到六张时没升版本：读取端对缺席的
  /// 表按空处理，旧包照样能读。那时升成 2 只会让「旧包导入新 App」这条
  /// 正常路径多出一个版本错误。
  ///
  /// 【为什么 v2 必须升】这次加进包的三张表（templates / recurring_plans
  /// / recurring_drafts）里，recurring_drafts.plan_id 是**外键指向
  /// recurring_plans**。如果沿用「缺表按空处理」，用户从 v1 包恢复后
  /// 会得到一个「计划没了、草稿也没了」的账本 —— 看起来成功，实际
  /// 静默丢失。升到 2 让 v1 包走专门的兼容导入路径：补完核心账目，
  /// 再明确告诉用户「这份备份早于模板与周期账单，那两块没有」。
  ///
  /// 兼容规则（见 [_readHeader] / [_readData]）：**只拒收比自己新的包**，
  /// 旧包一律收下。备份功能最不该出的事，就是把用户手里唯一那份
  /// 历史数据判成「不兼容」。
  static const int formatVersion = 2;

  /// 能被本机读取的最低格式版本（含）。
  static const int minReadableFormatVersion = 1;

  /// header.format 的固定值，用来一眼认出这是本应用的备份。
  static const String formatTag = 'ledger-backup';

  /// 按外键依赖顺序排列的表名。
  ///
  /// 导入必须按这个顺序插入：transactions 引用 accounts / categories /
  /// projects，先插子表会被外键约束拦下（PRAGMA foreign_keys = ON）。
  /// 删除时反过来（先删子表）。
  /// v10 起扩到六张：原来只搬四张核心表，分类预算和月度总预算不在包里 ——
  /// 用户换机恢复后预算整片消失，而且**不会报错**，因为「没设预算」和
  /// 「预算没搬过来」在界面上长得一模一样。已设的预算是一条独立的用户决定，
  /// 不属于可以从流水重算出来的派生量，必须跟着账本走。
  ///
  /// 两张预算表都引用 categories / 无外键指向 transactions，所以排在
  /// categories 之后、transactions 之前插入，删除时反序即可满足外键约束。
  /// v2 起扩到九张：补上 templates / recurring_plans / recurring_drafts。
  ///
  /// 这三张表和预算一样，是**用户自己做过的决定**，不是能从流水重算出来的
  /// 派生量：一个「每月 15 号房租 3500」的计划，换机后从零重建不可能——
  /// 用户以为它在，其实早就没了，而且直到下个月 15 号才会发现。
  ///
  /// 插入顺序受外键约束：recurring_drafts 引用 recurring_plans，
  /// 而两者都引用 accounts / categories / projects，所以必须排在
  /// 三者之后；templates 同理。删除时反序即可。
  ///
  /// 刻意**不**进包的两张：
  /// - snapshots：本地快照的 payload 是整包 JSON，把快照塞进备份等于
  ///   把「备份的备份」层层嵌套，体积会指数级膨胀；
  /// - operation_logs / sync_logs：日志记录的是「这台设备上发生过什么」，
  ///   换机后它不是用户的账本数据，混进包里只会让「恢复」多出别人的历史。
  static const List<String> tableOrder = <String>[
    'accounts',
    'categories',
    'projects',
    'templates',
    'recurring_plans',
    'budget_months',
    'category_budgets',
    'recurring_drafts',
    'transactions',
  ];

  /// 全量导出四张表。
  Future<ExportPayload> exportToJson({bool pretty = true}) async {
    final Map<String, Object?> data = <String, Object?>{};
    int total = 0;
    for (final String table in tableOrder) {
      final List<Map<String, Object?>> rows = await _db.query(table);
      data[table] = rows;
      total += rows.length;
    }

    final Map<String, Object?> payload = <String, Object?>{
      'header': <String, Object?>{
        'format': formatTag,
        'format_version': formatVersion,
        'schema_version': kDatabaseVersion,
        'app_version': appVersion,
        'export_timestamp': DateTime.now().millisecondsSinceEpoch,
        'record_count': total,
        'tables': tableOrder,
      },
      'data': data,
    };

    final String json = pretty
        ? const JsonEncoder.withIndent('  ').convert(payload)
        : jsonEncode(payload);
    return ExportPayload(json: json, recordCount: total);
  }

  /// 从 JSON 恢复。
  ///
  /// [clearExisting] 为 true 时先清空四张表（顺序与插入相反）。
  ///
  /// 整个恢复过程在一个事务里：中途任何一行不合法（缺主键、外键指向
  /// 不存在的账户）都会整体回滚，不会留下「导了一半」的库 —— 那种库
  /// 比没有备份更糟，因为用户以为恢复成功了。
  Future<ImportSummary> importFromJson(
    String jsonStr, {
    bool clearExisting = true,
  }) async {
    final Map<String, Object?> root;
    try {
      final Object? decoded = jsonDecode(jsonStr);
      if (decoded is! Map<String, Object?>) {
        throw const BackupFormatException('备份根节点不是 JSON 对象');
      }
      root = decoded;
    } on FormatException catch (error) {
      throw BackupFormatException('JSON 解析失败：${error.message}');
    }

    final Map<String, Object?> header = _readHeader(root);
    final Map<String, Object?> data = _readData(root, header);
    final int sourceFormat =
        (header['format_version'] as num?)?.toInt() ?? minReadableFormatVersion;

    return _db.transaction<ImportSummary>((Transaction txn) async {
      if (clearExisting) {
        // 先删子表再删父表，否则外键约束会拦住 accounts 的删除。
        for (final String table in tableOrder.reversed) {
          await txn.delete(table);
        }
      }

      final Map<String, int> inserted = <String, int>{};
      for (final String table in tableOrder) {
        final List<Map<String, Object?>> rows =
            (data[table]! as List<Object?>).cast<Map<String, Object?>>();
        for (int i = 0; i < rows.length; i++) {
          try {
            await txn.insert(
              table,
              _sanitizeRow(table, rows[i]),
              conflictAlgorithm: ConflictAlgorithm.abort,
            );
          } on DatabaseException catch (error) {
            // sqflite 的原始报错是 'UNIQUE constraint failed: accounts.id'，
            // 用户看不懂，也定位不到是哪一行。补上表名与行号，整个事务照旧回滚。
            throw BackupFormatException(
              '导入 $table 第 ${i + 1} 行失败：${error.getResultCode() ?? error}',
            );
          }
        }
        inserted[table] = rows.length;
      }

      return ImportSummary(
        accounts: inserted['accounts'] ?? 0,
        categories: inserted['categories'] ?? 0,
        projects: inserted['projects'] ?? 0,
        budgetMonths: inserted['budget_months'] ?? 0,
        categoryBudgets: inserted['category_budgets'] ?? 0,
        templates: inserted['templates'] ?? 0,
        recurringPlans: inserted['recurring_plans'] ?? 0,
        recurringDrafts: inserted['recurring_drafts'] ?? 0,
        transactions: inserted['transactions'] ?? 0,
        cleared: clearExisting,
        sourceFormatVersion: sourceFormat,
      );
    });
  }

  /// 往返自检：导出一次，再把包里的行与库里的行逐列比对。
  ///
  /// 能抓到的三类问题：
  /// 1. 库里某列不在 [_columns] 白名单里 —— 导出会把它裁掉，恢复后丢失；
  /// 2. 行数对不上（导出中途库被改）；
  /// 3. 某一格的值与库里不同（类型被隐式转换、空值被吞）。
  ///
  /// 只读，不改库、不写文件。备份页的「检查备份」与测试都走这里。
  Future<BackupRoundTripReport> verifyRoundTrip() async {
    final ExportPayload payload = await exportToJson(pretty: false);
    final Map<String, Object?> root =
        jsonDecode(payload.json) as Map<String, Object?>;
    final Map<String, Object?> data = (root['data']! as Map<String, Object?>);
    final List<String> issues = <String>[];

    for (final String table in tableOrder) {
      final List<Map<String, Object?>> live = await _db.query(table);
      final List<Object?> packed =
          (data[table] as List<Object?>?) ?? const <Object?>[];
      if (live.length != packed.length) {
        issues.add('$table: 库里有 ${live.length} 行，包里只有 ${packed.length} 行');
      }
      final Set<String> allowed = _columnsOf(table);
      final Set<String> dropped = <String>{};
      for (final Map<String, Object?> row in live) {
        for (final String key in row.keys) {
          if (!allowed.contains(key)) dropped.add(key);
        }
      }
      if (dropped.isNotEmpty) {
        issues.add('$table: 白名单缺列 ${dropped.toList()..sort()}（导出会丢掉这些列）');
      }
      final Map<String, Map<String, Object?>> packedByKey =
          <String, Map<String, Object?>>{};
      for (final Object? raw in packed) {
        final Map<String, Object?> row = raw! as Map<String, Object?>;
        packedByKey[_keyOf(table, row)] = row;
      }
      for (final Map<String, Object?> row in live) {
        final String key = _keyOf(table, row);
        final Map<String, Object?>? back = packedByKey[key];
        if (back == null) {
          issues.add('$table: 主键 $key 不在包里');
          continue;
        }
        for (final MapEntry<String, Object?> cell in row.entries) {
          if (!allowed.contains(cell.key)) continue;
          if (!back.containsKey(cell.key)) {
            issues.add('$table.$key: 缺字段 ${cell.key}');
            continue;
          }
          final Object? a = _normalize(cell.value);
          final Object? b = _normalize(back[cell.key]);
          if (a != b) {
            issues.add('$table.$key.${cell.key}: 库里 $a，包里 $b');
          }
        }
      }
    }

    return BackupRoundTripReport(
      records: payload.recordCount,
      issues: issues,
    );
  }

  /// 各表的主键列：两张预算表的主键不是 id。
  static String _keyOf(String table, Map<String, Object?> row) {
    final String column = table == 'budget_months' ? 'month' : 'id';
    return '${row[column]}';
  }

  /// 比较前统一类型：JSON 里 int 可能回来成 num，bool 落库是 0/1。
  static Object? _normalize(Object? value) {
    if (value == null) return null;
    if (value is bool) return value ? 1 : 0;
    if (value is num) return value.toInt();
    return value;
  }

  /// 只读校验：不写库，返回这份备份里有多少条、能不能导入。
  Future<ImportSummary> inspect(String jsonStr) async {
    final Map<String, Object?> root =
        jsonDecode(jsonStr) as Map<String, Object?>;
    final Map<String, Object?> header = _readHeader(root);
    final Map<String, Object?> data = _readData(root, header);
    int count(String table) =>
        ((data[table] as List<Object?>?) ?? const <Object?>[]).length;
    return ImportSummary(
      accounts: count('accounts'),
      categories: count('categories'),
      projects: count('projects'),
      budgetMonths: count('budget_months'),
      categoryBudgets: count('category_budgets'),
      templates: count('templates'),
      recurringPlans: count('recurring_plans'),
      recurringDrafts: count('recurring_drafts'),
      transactions: count('transactions'),
      cleared: false,
    );
  }

  Map<String, Object?> _readHeader(Map<String, Object?> root) {
    final Object? headerRaw = root['header'];
    if (headerRaw is! Map<String, Object?>) {
      throw const BackupFormatException('缺少 header 段');
    }
    if (headerRaw['format'] != formatTag) {
      throw BackupFormatException('不是本应用的备份文件（format=${headerRaw['format']}）');
    }
    final int formatVer = (headerRaw['format_version'] as num?)?.toInt() ?? 0;
    if (formatVer > formatVersion) {
      // 比自己新的包读不了：它可能带着本机还不认识的外键关系。
      throw BackupFormatException(
        '备份来自更新的格式（v$formatVer > 本机 v$formatVersion），请先升级 App',
      );
    }
    if (formatVer < minReadableFormatVersion) {
      throw BackupFormatException(
        '备份格式版本 v$formatVer 太旧（最低可读 v$minReadableFormatVersion）',
      );
    }
    final int schemaVer = (headerRaw['schema_version'] as num?)?.toInt() ?? 0;
    if (schemaVer > kDatabaseVersion) {
      throw BackupFormatException(
        '备份来自更新的版本（schema v$schemaVer > 本机 v$kDatabaseVersion），'
        '请先升级 App 再恢复',
      );
    }
    return headerRaw;
  }

  /// 读 data 段，并把「包里没有的表」补成空数组。
  ///
  /// 【为什么缺表不算错】format_version 一直是 1，但包里的表从四张变成了
  /// 六张。升级前导出的包没有 budget_months / category_budgets —— 那两个键
  /// 缺席是**正常的历史事实**，不是文件坏了。若在这里抛异常，用户手里
  /// 唯一的旧备份会突然打不开，而这正是备份功能最不该出的事。
  /// 补成空数组后，导入时那两张表被跳过，旧包里的账一分不少。
  Map<String, Object?> _readData(
    Map<String, Object?> root,
    Map<String, Object?> header,
  ) {
    final Object? dataRaw = root['data'];
    if (dataRaw is! Map<String, Object?>) {
      throw const BackupFormatException('缺少 data 段');
    }
    final Map<String, Object?> data = <String, Object?>{
      for (final MapEntry<String, Object?> e in dataRaw.entries) e.key: e.value,
    };
    for (final String table in tableOrder) {
      final Object? rows = data[table];
      if (rows == null) {
        data[table] = const <Object?>[];
        continue;
      }
      if (rows is! List<Object?>) {
        throw BackupFormatException('data.$table 不是数组');
      }
      for (final Object? row in rows) {
        if (row is! Map<String, Object?>) {
          throw BackupFormatException('data.$table 里存在非对象行');
        }
      }
    }

    // record_count 与实际行数不符 → 文件被截断或被手改过。宁可拒收。
    //
    // 只累加**包里真的出现过的表**：四表时代的旧包 record_count 只算了
    // 四张表，若这里按六张表求和，旧包会被判成「少了 N 条」而拒收。
    final int declared = (header['record_count'] as num?)?.toInt() ?? -1;
    if (declared >= 0) {
      final int actual = dataRaw.keys
          .where(tableOrder.contains)
          .map((String t) =>
              ((dataRaw[t] as List<Object?>?) ?? const <Object?>[]).length)
          .fold<int>(0, (int a, int b) => a + b);
      if (declared != actual) {
        throw BackupFormatException(
          '记录数校验失败：header 声明 $declared 条，实际 $actual 条（文件可能被截断或篡改）',
        );
      }
    }
    return data;
  }

  /// 只保留该表 DDL 里真实存在的列。
  ///
  /// 旧版本备份可能少列（新版本加的），未来备份可能多列（本机没升）。
  /// 直接 insert 会在「多列」时抛 no such column。这里按表裁剪，
  /// 缺的列交给 DDL 的 DEFAULT 补。
  static Map<String, Object?> _sanitizeRow(
    String table,
    Map<String, Object?> row,
  ) {
    final Set<String> allowed = _columnsOf(table);
    final Map<String, Object?> out = <String, Object?>{};
    for (final MapEntry<String, Object?> entry in row.entries) {
      if (allowed.contains(entry.key)) {
        out[entry.key] = entry.value;
      }
    }
    return out;
  }

  static const Map<String, Set<String>> _columns = <String, Set<String>>{
    'accounts': <String>{
      'id',
      'name',
      'balance',
      'icon',
      'is_active',
      // v3 就有的列，白名单一直漏着：导出再导回来，负债账户会变成资产，
      // 净值凭空多出两倍欠款。补在这里，老备份仍能导入（缺列走 DDL 默认）。
      'kind',
      // v7 新增两列。
      'subtype',
      'credit_limit_cents',
      // v8 新增两列（信用卡账单周期）。漏在这里的后果比丢一个数字更隐蔽：
      // 换机恢复后账单日回归 0，还款提醒直接不响，用户不会发现。
      'bill_day',
      'due_day',
      'created_at'
    },
    'categories': <String>{
      'id',
      'name',
      'type',
      'icon',
      'sort_order',
      // v2 就有的列，同样一直漏着：归档分类恢复后全部复活，
      // 用户升级前的整理白做。
      'is_archived',
    },
    'projects': <String>{
      'id',
      'name',
      'initial_investment',
      // v3 / v4 的三个列，此前漏在白名单外：恢复后项目预算、利润目标、
      // 回本口径全部归零/回落成 fixed，进度条会凭空消失。
      'budget_cents',
      'profit_target_cents',
      'break_even_basis',
      'status',
      'include_in_global',
      'created_at',
    },
    // v2 新进包的三张配置表。列清单逐列对齐 DDL；
    // 少一列等于换机后静默丢一个字段（比如模板的 use_count 归零，
    // 用户最常用的模板会掉到列表末尾）。
    'templates': <String>{
      'id',
      'name',
      'type',
      'amount',
      'category_id',
      'account_id',
      'target_account_id',
      'project_id',
      'note',
      'sort_order',
      'use_count',
      'created_at',
    },
    'recurring_plans': <String>{
      'id',
      'name',
      'type',
      'amount',
      'category_id',
      'account_id',
      'target_account_id',
      'project_id',
      'note',
      'frequency',
      'day_of_week',
      'day_of_month',
      'next_due_at',
      'last_run_at',
      'is_enabled',
      'created_at',
    },
    'recurring_drafts': <String>{
      'id',
      'plan_id',
      'name',
      'type',
      'amount',
      'category_id',
      'account_id',
      'target_account_id',
      'project_id',
      'note',
      'due_at',
      'status',
      'created_at',
    },
    // v10 新进包的两张预算表。
    'budget_months': <String>{
      'month',
      'limit_cents',
      'created_at',
      'updated_at',
    },
    'category_budgets': <String>{
      'id',
      'month',
      'category_id',
      'limit_cents',
      'created_at',
      'updated_at',
    },
    'transactions': <String>{
      'id',
      'amount',
      'type',
      'category_id',
      'account_id',
      'target_account_id',
      'project_id',
      'date',
      'note',
      'source_type',
      'raw_input',
      'tags',
      'created_at',
      'updated_at',
    },
  };

  static Set<String> _columnsOf(String table) {
    final Set<String>? columns = _columns[table];
    if (columns == null) {
      throw ArgumentError.value(table, 'table', '未知表名');
    }
    return columns;
  }
}

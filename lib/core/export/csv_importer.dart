import '../../features/transactions/data/models/transaction_model.dart';
import '../money.dart';

/// CSV 导入：把 [CsvExporter] 导出的文本读回结构化行（V10 二）。
///
/// 【为什么要有它】导出的文件以前是单向的 —— 用户能导出却导不回来，
/// 换机、清理重装、或者拿 Excel 批量改过一遍之后，那些数据就只是
/// 一个躺在文件夹里的附件。有进有出，导出才算「数据是我的」。
///
/// 三条规矩：
/// 1. **只解析，不碰数据库**。名字能不能对上账户、分类要不要新建，
///    那是 [CsvImportService] 的事。解析器做成纯函数，才能一行一行
///    单测到边界（引号里带逗号、引号里带换行、缺列、列序打乱）。
/// 2. **按表头定位列，不按位置**。用户很可能在 Excel 里插了一列、
///    或者把「备注」拖到前面。位置写死就会把备注读成金额。
/// 3. **错的行走 issues，不抛异常**。一份 800 行的表里有一行日期写成
///    「2026-13-01」，该做的是导入其余 799 行并告诉用户第 8 行有问题，
///    而不是整包失败。
class CsvImporter {
  const CsvImporter._();

  /// 表头别名。左边是导出用的正名，右边是用户可能在 Excel 里改成/
  /// 别的工具导出的写法。全部按去空格后的文本比对。
  static const Map<String, List<String>> headerAliases = <String, List<String>>{
    'date': <String>['日期', 'date', '交易日期'],
    'time': <String>['时间', 'time'],
    'type': <String>['类型', 'type', '收支'],
    'amount': <String>['金额(元)', '金额（元）', '金额', 'amount'],
    'category': <String>['分类', 'category'],
    'account': <String>['账户', 'account', '账户名'],
    'target': <String>['转入账户', 'target', '对方账户'],
    'project': <String>['归属', 'project', '项目'],
    'note': <String>['备注', 'note', '说明'],
    'tags': <String>['标签', 'tags'],
    'source': <String>['来源', 'source'],
  };

  /// 解析整份 CSV。返回能用的行 + 逐行问题。
  static CsvParseResult parse(String text) {
    final List<List<String>> records = _splitRecords(_stripBom(text));
    if (records.isEmpty) {
      return const CsvParseResult(
        rows: <CsvImportRow>[],
        issues: <CsvRowIssue>[CsvRowIssue(record: 0, message: '文件是空的')],
      );
    }
    final Map<String, int> index = _mapHeader(records.first);
    final List<CsvRowIssue> issues = <CsvRowIssue>[];
    final List<String> missing = <String>[];
    if (!index.containsKey('date')) missing.add('日期');
    if (!index.containsKey('amount')) missing.add('金额(元)');
    if (!index.containsKey('type')) missing.add('类型');
    if (missing.isNotEmpty) {
      return CsvParseResult(
        rows: const <CsvImportRow>[],
        issues: <CsvRowIssue>[
          CsvRowIssue(record: 0, message: '表头缺少必需的列：${missing.join('、')}'),
        ],
      );
    }

    final List<CsvImportRow> rows = <CsvImportRow>[];
    for (int i = 1; i < records.length; i++) {
      final List<String> cells = records[i];
      if (cells.every((String c) => c.trim().isEmpty)) continue;
      final int record = i + 1;
      final String dateText = _at(cells, index['date']);
      final String amountText = _at(cells, index['amount']);
      final String typeText = _at(cells, index['type']);

      final int? dateMs = _parseDate(
        dateText,
        index.containsKey('time') ? _at(cells, index['time']) : '',
      );
      if (dateMs == null) {
        issues.add(CsvRowIssue(
          record: record,
          message: '日期读不出来：「$dateText」',
        ));
        continue;
      }
      final int? amountCents = Money.tryParseCents(amountText);
      if (amountCents == null || amountCents <= 0) {
        issues.add(CsvRowIssue(
          record: record,
          message: '金额读不出来或不是正数：「$amountText」',
        ));
        continue;
      }
      final TransactionType? type = _parseType(typeText);
      if (type == null) {
        issues.add(CsvRowIssue(
          record: record,
          message: '类型只认「支出 / 收入 / 转账」：「$typeText」',
        ));
        continue;
      }

      final String? categoryName =
          _clean(_at(cells, index['category']), emptyAsNull: true);
      final String? accountName =
          _clean(_at(cells, index['account']), emptyAsNull: true);
      final String? targetName =
          _clean(_at(cells, index['target']), emptyAsNull: true);
      final String? projectName = _clean(
        _at(cells, index['project']),
        emptyAsNull: true,
        dropPersonal: true,
      );
      final String? note = _clean(_at(cells, index['note']), emptyAsNull: true);
      final List<String> tags = _splitTags(_at(cells, index['tags']));

      rows.add(CsvImportRow(
        record: record,
        dateMs: dateMs,
        type: type,
        amountCents: amountCents,
        categoryName: categoryName,
        accountName: accountName,
        targetAccountName: targetName,
        projectName: projectName,
        note: note,
        tags: tags,
        sourceType: _parseSource(_at(cells, index['source'])),
      ));
    }
    return CsvParseResult(rows: rows, issues: issues);
  }

  /// 拆记录。RFC 4180：引号内的逗号与换行都是内容，`""` 表示一个引号。
  ///
  /// 手写状态机而不是 `split(',')`：备注里写「买了 3 个，花了 15 元」
  /// 带全角逗号是常事，带了半角逗号就会整行错位 —— 而错位之后每一列
  /// 都「读得出来」，只是全是错的，比直接报错更坏。
  static List<List<String>> _splitRecords(String text) {
    final List<List<String>> records = <List<String>>[];
    List<String> current = <String>[];
    final StringBuffer cell = StringBuffer();
    bool inQuotes = false;
    bool cellTouched = false;

    void endCell() {
      current.add(cell.toString());
      cell.clear();
      cellTouched = false;
    }

    void endRecord() {
      endCell();
      records.add(current);
      current = <String>[];
    }

    for (int i = 0; i < text.length; i++) {
      final String ch = text[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          cell.write(ch);
        }
        continue;
      }
      if (ch == '"') {
        inQuotes = true;
        cellTouched = true;
        continue;
      }
      if (ch == ',') {
        endCell();
        continue;
      }
      if (ch == '\r') {
        if (i + 1 < text.length && text[i + 1] == '\n') i++;
        endRecord();
        continue;
      }
      if (ch == '\n') {
        endRecord();
        continue;
      }
      cell.write(ch);
      cellTouched = true;
    }
    if (cellTouched || cell.isNotEmpty || current.isNotEmpty) endRecord();
    return records;
  }

  static String _stripBom(String text) =>
      text.startsWith('\uFEFF') ? text.substring(1) : text;

  static Map<String, int> _mapHeader(List<String> header) {
    final Map<String, int> index = <String, int>{};
    for (int i = 0; i < header.length; i++) {
      final String raw = header[i].trim().replaceAll(' ', '');
      if (raw.isEmpty) continue;
      for (final MapEntry<String, List<String>> entry
          in headerAliases.entries) {
        if (index.containsKey(entry.key)) continue;
        if (entry.value.any((String alias) => alias == raw)) {
          index[entry.key] = i;
          break;
        }
      }
    }
    return index;
  }

  static String _at(List<String> cells, int? index) {
    if (index == null || index < 0 || index >= cells.length) return '';
    return cells[index];
  }

  static String? _clean(
    String raw, {
    bool emptyAsNull = false,
    bool dropPersonal = false,
  }) {
    final String text = raw.trim();
    if (emptyAsNull && text.isEmpty) return null;
    if (dropPersonal && text == '个人日常') return null;
    return text;
  }

  /// 'YYYY-MM-DD' + 'HH:mm' -> 本地时区的毫秒时间戳。
  ///
  /// 导出时按本地时区拆的日期与时间，读回来也必须按本地时区拼，
  /// 否则晚上八点之后记的账会漂到第二天。
  static int? _parseDate(String dateText, String timeText) {
    final String raw =
        dateText.trim().replaceAll('/', '-').replaceAll('.', '-');
    if (raw.isEmpty) return null;
    final List<String> parts = raw.split('-');
    if (parts.length != 3) return null;
    final int? year = int.tryParse(parts[0]);
    final int? month = int.tryParse(parts[1]);
    final int? day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    int hour = 0;
    int minute = 0;
    final List<String> clock = timeText.trim().split(':');
    if (clock.length >= 2) {
      hour = int.tryParse(clock[0]) ?? 0;
      minute = int.tryParse(clock[1]) ?? 0;
    }
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
      hour = 0;
      minute = 0;
    }
    final DateTime at = DateTime(year, month, day, hour, minute);
    // DateTime 会把 2 月 31 日滚到 3 月 3 日 —— 这种「读出来了但日期不对」
    // 必须挡掉，否则用户会拿到一笔凭空多出来的三月流水。
    if (at.year != year || at.month != month || at.day != day) return null;
    return at.millisecondsSinceEpoch;
  }

  static TransactionType? _parseType(String raw) {
    switch (raw.trim()) {
      case '支出':
      case 'expense':
        return TransactionType.expense;
      case '收入':
      case 'income':
        return TransactionType.income;
      case '转账':
      case 'transfer':
        return TransactionType.transfer;
    }
    return null;
  }

  static TransactionSource _parseSource(String raw) {
    switch (raw.trim()) {
      case '拍照识别':
        return TransactionSource.aiOcr;
      case '语音':
        return TransactionSource.aiVoice;
      case '对账调整':
        return TransactionSource.systemAdjustment;
      case '自动捕获':
        return TransactionSource.autoCapture;
    }
    return TransactionSource.manual;
  }

  /// 标签在导出里是 ' / ' 连接；用户手改时也可能用半角或全角逗号。
  static List<String> _splitTags(String raw) {
    final String text = raw.trim();
    if (text.isEmpty) return const <String>[];
    final List<String> parts = text
        .split(RegExp(r'\s*/\s*|[,，、]'))
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty)
        .toList(growable: false);
    return parts.toSet().toList(growable: false);
  }
}

/// 一行能用的导入数据（名字还没换成 id）。
class CsvImportRow {
  const CsvImportRow({
    required this.record,
    required this.dateMs,
    required this.type,
    required this.amountCents,
    this.categoryName,
    this.accountName,
    this.targetAccountName,
    this.projectName,
    this.note,
    this.tags = const <String>[],
    this.sourceType = TransactionSource.manual,
  });

  /// 在文件里是第几条记录（表头算第 1 条）。报错时用它定位。
  final int record;
  final int dateMs;
  final TransactionType type;
  final int amountCents;
  final String? categoryName;
  final String? accountName;
  final String? targetAccountName;
  final String? projectName;
  final String? note;
  final List<String> tags;
  final TransactionSource sourceType;
}

/// 一行的问题。
class CsvRowIssue {
  const CsvRowIssue({required this.record, required this.message});

  /// 第几条记录（表头算第 1 条）；0 表示整份文件的问题。
  final int record;
  final String message;

  String get label => record <= 0 ? message : '第 $record 条：$message';
}

/// 解析结果。
class CsvParseResult {
  const CsvParseResult({required this.rows, required this.issues});

  final List<CsvImportRow> rows;
  final List<CsvRowIssue> issues;

  int get total => rows.length + issues.length;
  bool get hasRows => rows.isNotEmpty;
  bool get hasIssues => issues.isNotEmpty;
}

import '../../features/transactions/data/models/account_model.dart';
import '../../features/transactions/data/models/category_model.dart';
import '../../features/transactions/data/models/transaction_model.dart';
import '../../features/projects/data/models/project_model.dart';
import '../money.dart';

/// CSV 导出（指令 22）。
///
/// 三条硬规矩，都是为了「导出的文件能直接喂给 Excel / Numbers 打开」：
/// 1. **UTF-8 BOM**：没有 BOM，Excel 在中文 Windows 上会按 GBK 解码，
///    整列中文变成乱码 —— 这是最常见的投诉，不是编码错误而是缺了三个字节。
/// 2. **CRLF 换行**：Excel 对纯 \n 的兼容性时好时坏，RFC 4180 本身也要求 CRLF。
/// 3. **字段一律加引号并转义**：备注里写「买了 3 个，花了 15 元」带逗号，
///    不加引号会被切成两列，整行错位。
class CsvExporter {
  const CsvExporter._();

  /// UTF-8 BOM。Excel 靠它认出「这是 UTF-8」。
  static const String bom = '\uFEFF';

  static const String lineEnding = '\r\n';

  /// 表头。列顺序与 [build] 的输出一一对应。
  static const List<String> headers = <String>[
    '日期',
    '时间',
    '类型',
    '金额(元)',
    '分类',
    '账户',
    '转入账户',
    '归属',
    '备注',
    '标签',
    '来源',
  ];

  /// 生成 CSV 文本（已含 BOM，可直接写文件）。
  ///
  /// [transactions] 由调用方按当前视角 / 筛选条件取好；这里不做任何过滤，
  /// 导出的就是屏幕上那批 —— 「导出的和看到的不是一回事」是最难解释的 bug。
  static String build({
    required List<TransactionModel> transactions,
    required Map<String, String> accountNames,
    required Map<String, String> categoryNames,
    required Map<String, String> projectNames,
  }) {
    final StringBuffer out = StringBuffer(bom);
    out.write(headers.map(_cell).join(','));
    out.write(lineEnding);
    for (final TransactionModel t in transactions) {
      final DateTime at = DateTime.fromMillisecondsSinceEpoch(t.date);
      out.write(<String>[
        _date(at),
        _time(at),
        _typeLabel(t.type),
        Money.formatCents(t.amountCents),
        categoryNames[t.categoryId] ?? '',
        accountNames[t.accountId] ?? '',
        accountNames[t.targetAccountId] ?? '',
        t.projectId == null ? '个人日常' : (projectNames[t.projectId] ?? '已删除项目'),
        t.note ?? '',
        t.tags.join(' / '),
        _sourceLabel(t.sourceType),
      ].map(_cell).join(','));
      out.write(lineEnding);
    }
    return out.toString();
  }

  /// 从模型列表直接建名字表，省得调用方到处拼 Map。
  static Map<String, String> accountNameMap(List<AccountModel> accounts) =>
      <String, String>{for (final AccountModel a in accounts) a.id: a.name};

  static Map<String, String> categoryNameMap(List<CategoryModel> categories) =>
      <String, String>{for (final CategoryModel c in categories) c.id: c.name};

  static Map<String, String> projectNameMap(List<ProjectModel> projects) =>
      <String, String>{for (final ProjectModel p in projects) p.id: p.name};

  /// 建议文件名：ledger-20261101_20261130.csv。
  static String suggestFileName({int? startMs, int? endMs, int? nowMs}) {
    final int stamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final String range = (startMs == null && endMs == null)
        ? _compact(DateTime.fromMillisecondsSinceEpoch(stamp))
        : ((startMs == null
                ? 'earliest'
                : _compact(DateTime.fromMillisecondsSinceEpoch(startMs))) +
            '_' +
            (endMs == null
                ? 'latest'
                : _compact(DateTime.fromMillisecondsSinceEpoch(endMs))));
    return 'ledger-' + range + '.csv';
  }

  static String _compact(DateTime t) =>
      t.year.toString() +
      t.month.toString().padLeft(2, '0') +
      t.day.toString().padLeft(2, '0');

  static String _date(DateTime t) =>
      t.year.toString() +
      '-' +
      t.month.toString().padLeft(2, '0') +
      '-' +
      t.day.toString().padLeft(2, '0');

  static String _time(DateTime t) =>
      t.hour.toString().padLeft(2, '0') +
      ':' +
      t.minute.toString().padLeft(2, '0');

  static String _typeLabel(TransactionType type) => switch (type) {
        TransactionType.expense => '支出',
        TransactionType.income => '收入',
        TransactionType.transfer => '转账',
      };

  static String _sourceLabel(TransactionSource source) => switch (source) {
        TransactionSource.manual => '手动',
        TransactionSource.aiOcr => '拍照识别',
        TransactionSource.aiVoice => '语音',
        TransactionSource.systemAdjustment => '对账调整',
        TransactionSource.sample => '示例',
        TransactionSource.autoCapture => '自动捕获',
      };

  /// 单个字段加引号。内部的 `"` 变成 `""`（RFC 4180）。
  static String _cell(String raw) => '"' + raw.replaceAll('"', '""') + '"';
}

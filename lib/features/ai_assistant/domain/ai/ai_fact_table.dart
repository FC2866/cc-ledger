/// AI 结果的事实表与模板渲染（V32）。
///
/// 【这一层为什么必须存在】模型输出的不是数字，是句子。句子里的数字如果由
/// 模型自己写，那个数字可能是猜的，而本地没有任何办法验它。所以约定是：
/// 模型只输出带占位符的模板（`{{c1}} 占了 {{p1}}`），数字由本地按 key 填
/// 进去。这一层就是那个填空器 + 三道关卡。
///
/// 【三道关卡，任何一道不过就整句丢掉】丢掉不是降级，是保护：少显示一句话
/// 的代价远小于显示一个错的数字。
/// 1. 一个占位符都没有 → 它在自由发挥，不是我们要的格式。
/// 2. 引用了本地没算过的 key → 它在编。
/// 3. 去掉占位符后还剩阿拉伯数字 → 它自己在写数字，没走引用。
///
/// 【为什么不拦中文数字】「三千」这类拦不住 —— 「一起」「一周」「万一」都是
/// 常用词，误伤率比漏放率高得多。那层靠提示词约束，不做代码硬拦。
library;

import 'dart:collection';

/// 一张「key → 已经格式化好的值」的表。
///
/// 值必须是本地算完再格式化好的字符串（`餐饮 ¥1027.50`、`34%`），
/// 不在渲染阶段做任何运算 —— 算数只发生在一个地方（AssistantQueryService），
/// 渲染层碰数字就会出「卡片说 3200、复盘页说 3150」这种事故。
class AiFactTable {
  AiFactTable(Map<String, String> facts)
      : _facts =
            UnmodifiableMapView<String, String>(Map<String, String>.of(facts));

  final Map<String, String> _facts;

  /// 只读视图，给 prompt 构造用（要把这些事实原样念给模型听）。
  Map<String, String> get facts => _facts;

  bool get isEmpty => _facts.isEmpty;

  /// 一张表最多放这么多条事实：超过之后模型会开始挑着说，而挑错的那条
  /// 我们分不出来。宁可少给。
  static const int maxFacts = 24;

  /// 一句话最多引用这么多个占位符。超过说明它在堆砌。
  static const int maxRefsPerLine = 6;

  /// 一条 insight 最多保留这么多句话。
  static const int maxPoints = 4;

  static final RegExp _ref = RegExp(r'\{\{(\w+)\}\}');
  static final RegExp _digit = RegExp(r'[0-9０-９]');

  /// 展开一条模板。返回 null 表示这句不可信，调用方直接丢弃。
  String? render(String template) {
    final String raw = template.trim();
    if (raw.isEmpty) return null;

    final List<String> refs = <String>[
      for (final RegExpMatch m in _ref.allMatches(raw)) m.group(1)!,
    ];

    // 关卡 ①：没有占位符 = 它在自由发挥。
    if (refs.isEmpty) return null;
    if (refs.length > maxRefsPerLine) return null;

    // 关卡 ②：引用了本地没算过的 key = 它在编。
    for (final String ref in refs) {
      if (!_facts.containsKey(ref)) return null;
    }

    // 关卡 ③：去掉占位符后还剩阿拉伯数字 = 它自己写了数字。
    if (_digit.hasMatch(raw.replaceAll(_ref, ''))) return null;

    final String out =
        raw.replaceAllMapped(_ref, (Match m) => _facts[m.group(1)]!).trim();
    // 填空后不该剩下任何花括号残渣；剩下就说明模板本身畸形。
    if (out.contains('{{') || out.contains('}}')) return null;
    return out;
  }

  /// 批量渲染：丢掉所有不可信的行，去重，截到上限。
  ///
  /// 返回空列表是正常结果 —— 调用方据此显示「这次没分析出可信的结论」，
  /// 而不是把半句残句摆上去。
  List<String> renderAll(Iterable<String> templates) {
    final Set<String> seen = <String>{};
    final List<String> out = <String>[];
    for (final String tpl in templates) {
      final String? line = render(tpl);
      if (line == null) continue;
      if (!seen.add(line)) continue;
      out.add(line);
      if (out.length >= maxPoints) break;
    }
    return out;
  }
}

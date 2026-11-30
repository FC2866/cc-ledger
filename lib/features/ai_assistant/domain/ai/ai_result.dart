import 'ai_fact_table.dart';

/// 一次 AI 分析的最终产物：已经渲染好、已经过校验的句子。
///
/// 【为什么这里只有字符串】数字在 AiFactTable.render 那一步就已经填进句子了，
/// 到这一层不该再有可运算的东西。UI 只负责摆，不负责算 —— 和
/// insight_card_data.dart 顶部那条口径一致。
class AiInsight {
  const AiInsight({
    required this.headline,
    required this.points,
    required this.usedFacts,
    this.degraded = false,
  });

  /// 一句总结。可能为空串（模型只给了分点，没给标题）。
  final String headline;

  /// 分点，已经丢掉所有不可信的行，最多 AiFactTable.maxPoints 条。
  final List<String> points;

  /// 这次真正被引用到的事实 key，用来在卡片底部标「基于 N 项数据」。
  final Map<String, String> usedFacts;

  /// true = 有句子被关卡挡掉了，卡片上要显示一行「部分内容没通过校验」。
  /// 这比静默丢掉更诚实：用户知道模型想多说两句，只是没说成。
  final bool degraded;

  bool get isEmpty => headline.isEmpty && points.isEmpty;

  /// 从一张事实表 + 模型原始 JSON 构造。
  ///
  /// 模型返回的形状约定为：
  /// `{"headline": "{{c1}}占了{{p1}}", "points": ["...", "..."]}`
  ///
  /// 任何形状不对（不是 Map、headline 不是字符串、points 不是数组）都当作
  /// 「这次没分析出来」，返回 null，调用方显示一行灰字，不抛异常。
  static AiInsight? tryParse(Object? json, AiFactTable table) {
    if (json is! Map) return null;
    final Object? rawHeadline = json['headline'];
    final Object? rawPoints = json['points'];

    final List<String> rawTemplates = <String>[];
    if (rawHeadline is String) rawTemplates.add(rawHeadline);
    if (rawPoints is List) {
      for (final Object? item in rawPoints) {
        if (item is String) rawTemplates.add(item);
      }
    }
    if (rawTemplates.isEmpty) return null;

    final String? headline =
        rawHeadline is String ? table.render(rawHeadline) : null;
    final List<String> pointTemplates = <String>[
      if (rawPoints is List)
        for (final Object? item in rawPoints)
          if (item is String) item,
    ];
    final List<String> points = table.renderAll(pointTemplates);

    if (headline == null && points.isEmpty) return null;

    final Set<String> used = <String>{};
    final RegExp ref = RegExp(r'\{\{(\w+)\}\}');
    for (final String tpl in rawTemplates) {
      for (final RegExpMatch m in ref.allMatches(tpl)) {
        used.add(m.group(1)!);
      }
    }
    final Map<String, String> usedFacts = <String, String>{
      for (final String key in used)
        if (table.facts.containsKey(key)) key: table.facts[key]!,
    };

    // 有模板被挡掉 = 降级。用渲染前后的数量差判断，而不是命中哪一道关卡：
    // 具体是哪道关不重要，用户要的是「这次内容不全」这一个事实。
    final int expected = rawTemplates.length;
    final int got = (headline == null ? 0 : 1) + points.length;

    return AiInsight(
      headline: headline ?? '',
      points: points,
      usedFacts: usedFacts,
      degraded: got < expected,
    );
  }
}

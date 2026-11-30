library;

import 'ai_fact_table.dart';
import 'ai_task.dart';

/// 四个任务的提示词与上行数据构造（V32）。
///
/// 【这一层的两条铁律】
/// 1. 上行只发聚合后的数字，绝不发原始流水：不发账户名、不发备注、不发
///    项目名、不发单笔时间戳。理由不是洁癖 —— 这些对「解释数字意味着什么」
///    没有用，发出去只增加泄露面。
/// 2. 提示词必须把「数字只能引用占位符」说死，而且要在同一段里给出正例和
///    反例。只写「请勿编造数字」是请求，不是约束；给出 {{c1}} 的样例，
///    模型才知道该怎么写。

/// 所有任务共用的输出契约。单独抽出来是为了改一处四个任务同时生效。
const String _outputContract = '''
输出格式（必须严格遵守）：
你只能返回一个 JSON 对象，不要 Markdown、不要代码围栏、不要任何解释文字。

{"headline": "一句总结", "points": ["分点一", "分点二"]}

写句子的规则：
- 句子里所有金额、百分比、条数都必须写成占位符 {{c1}} {{p1}} {{n1}} 这种形式，
  由程序填空。你绝对不要在文字里自己写数字、金额、百分比。
- 只能用「可用事实」列表里出现过的 key。列表里没有的 key 一律不许用。
- headline 一句，points 两到三条，每条一句话，不要长段。
- 语气直白，说结论，不铺垫、不夸、不用感叹号。

正例：{"headline": "这个月主要是{{c1}}", "points": ["{{c1}}占了{{p1}}", "比上月{{d1}}"]}
反例（不要这样写）：{"headline": "你餐饮花了1027.5元，占了34%"}
''';

/// 给每个任务一段角色描述 + 关注点。
String _roleOf(AiTask task) {
  switch (task) {
    case AiTask.analyzeBill:
      return '你是一个记账 App 的账单分析员。用户刚点开「分析账单」，你要根据下面这次给出的'
          '本月支出结构，用两三句话说出这个月的钱主要花到哪了、结构上有什么值得注意的地方。'
          '不要给建议，不要评判用户花得多还是少，只描述结构。';
    case AiTask.findIssues:
      return '你是一个记账 App 的账本校对员。用户刚点了「找问题」，你要根据下面给出的'
          '疑似重复笔数、缺分类笔数、缺备注笔数，用两三句话说清楚这本账现在有哪些地方需要整理。'
          '只说事实和影响（比如「排行会算不准」），不要责备用户，不要给操作步骤。';
    case AiTask.saveTips:
      return '你是一个记账 App 的消费顾问。用户刚点了「怎么省」，你要根据下面的分类小计和'
          '上月同期，给两三条具体的建议。建议必须落在数字上（哪个分类、差多少），'
          '不要给「少喝奶茶」这种空话，不要说教。';
    case AiTask.trend:
      return '你是一个记账 App 的趋势观察员。用户刚点了「看趋势」，你要根据下面近几个月的'
          '总额，用两三句话说清楚走势（升还是降、什么时候拐的）。不要预测未来，'
          '不要给建议，只描述已经发生的变化。';
  }
}

/// 组一个任务的完整请求内容。
class AiPromptPackage {
  const AiPromptPackage(
      {required this.systemPrompt, required this.userPayload});

  final String systemPrompt;
  final String userPayload;
}

AiPromptPackage buildPrompt({
  required AiTask task,
  required AiFactTable table,
  required String scopeLabel,
}) {
  final StringBuffer facts = StringBuffer();
  table.facts.forEach((String key, String value) {
    facts.writeln('- ' + key + ' = ' + value);
  });

  final String system = _roleOf(task) + '\n\n' + _outputContract;

  final StringBuffer user = StringBuffer()
    ..write('统计范围：')
    ..writeln(scopeLabel)
    ..writeln()
    ..writeln('可用事实（左边的 key 就是你唯一能引用的占位符）：')
    ..write(facts.isEmpty ? '- （没有可用的数据）' : facts.toString());

  return AiPromptPackage(
    systemPrompt: system,
    userPayload: user.toString(),
  );
}

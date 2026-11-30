/// 本地规则意图解析器。
///
/// 【为什么它是主力而不是兜底】这条链路是「聊聊」页能不能用的底线：
/// 断网、没配模型、模型超时，用户还是得能记一笔、查一次。所以它不追求
/// 理解得多好，追求的是**永不失败**——认不准就给 low 置信度让用户补，
/// 而不是猜一个数字塞进账本。
///
/// 【它不做的三件事】
/// 1. 不写库。只产出 [ParsedIntent]（建议参数），落库要走 commit service。
/// 2. 不猜金额。解析不出就是 null，卡片上让用户自己填。
/// 3. 不做多笔推断（「早饭 12 午饭 25」拆两笔）——一期一张卡一条，
///    多笔是分流确认卡里的多条草稿，由 controller 组装，不由解析器造。
library;

import '../../../transactions/data/models/account_model.dart';
import '../../../transactions/data/models/category_model.dart';
import '../../../transactions/domain/brand_lexicon.dart';
import '../../../transactions/domain/category_cues.dart';
import '../../../transactions/domain/lexicon_synonyms.dart';
import '../models/parsed_intent.dart';
import 'amount_cents_parser.dart';

/// 一次规则解析的上下文：可选的分类、账户与「现在」。
///
/// 做成构造注入而不是每次调用传参，是因为解析过程中要反复用到
/// 「最长的分类名先试」这个排好序的表；每次 parse 都排一遍是白烧。
class LocalRuleParser {
  LocalRuleParser({
    required List<CategoryModel> categories,
    required List<AccountModel> accounts,
    required this.nowMs,
  })  : _categories = _sortByLengthDesc(categories),
        _accounts = _sortByLengthDesc2(accounts);

  final List<CategoryModel> _categories;
  final List<AccountModel> _accounts;
  final int nowMs;

  static List<CategoryModel> _sortByLengthDesc(List<CategoryModel> input) {
    final List<CategoryModel> copy = List<CategoryModel>.of(input)
      ..removeWhere((CategoryModel c) => c.isArchived);
    copy.sort((CategoryModel a, CategoryModel b) =>
        b.name.length.compareTo(a.name.length));
    return copy;
  }

  static List<AccountModel> _sortByLengthDesc2(List<AccountModel> input) {
    final List<AccountModel> copy = List<AccountModel>.of(input)
      ..removeWhere((AccountModel a) => !a.isActive);
    copy.sort((AccountModel a, AccountModel b) =>
        b.name.length.compareTo(a.name.length));
    return copy;
  }

  // ── 路由关键字 ─────────────────────────────────────────────────────────
  //
  // 顺序即优先级。「转账给招行」既含「转」也含账户，必须先判转账，
  // 否则会变成一笔「转出到招行」的支出，账户余额悄悄错掉。

  static final RegExp _transferWords =
      RegExp(r'转账|转给|转到|转入|转出|还款|还了|还清|还信用|还花呗|还白条|充值到|提现到');

  /// 被金额断开的转账句式：「从 A 转 500 到 B」。
  ///
  /// 上面那张表只认连写词，而中文最常见的一说就是这个样子 —— 中间
  /// 塞了金额，「转到」两个字根本挨不上。不认它就变成一笔「从 A 支出」，
  /// 两个账户都不动，余额悄悄错掉。
  static final RegExp _transferLoose =
      RegExp(r'从.{0,12}(转|转出|转账)|(转|转账).{0,12}(到|给)');
  static final RegExp _cleanWords =
      RegExp(r'去重|重复|整理|清理|清洗|补全|补分类|缺分类|漏了分类|没分类|对不上');
  static final RegExp _budgetWords = RegExp(r'预算|还能花|日均|剩多少|剩几天|超支|节奏|花超了|够不够');
  static final RegExp _insightWords =
      RegExp(r'占比|比例|分析|建议|趋势|为什么|对比|比上月|比上个月|多了|少了|大头|花在哪');
  static final RegExp _queryWords =
      RegExp(r'查|多少|几笔|统计|一共|总共|合计|汇总|花了|支出总额|收入总额|明细|看看|列一下|有哪些');

  /// 强查询词：只靠它就能断定「这是一句问话」。
  ///
  /// 【为什么从 _queryWords 里单拆一份】「一共」「花了」在陈述句里也常见
  /// （「一共花了 3000」是记账）。真正只属于问句的是这几个 —— 它们一旦
  /// 出现，句子里那些裸数字就是日期或月份，不该被当成金额去写库。
  static final RegExp _strongQueryWords =
      RegExp(r'多少|几笔|查|统计|合计|汇总|明细|看看|列一下|有哪些|支出总额|收入总额');

  /// 收支方向：先看句式里「谁给谁」，再看方向词站哪边。
  ///
  /// 【V47 为什么推倒重来】V46 及之前只有一层「有没有收入词」，命中不了
  /// 就当支出。这层错了两个方向：
  ///   · 「给我转了 20 块钱」「给我发了 200 块钱红包」—— 一个收入词都没有，
  ///     因为「红包收」这种组合在中文里根本不成词，于是整句按支出记；
  ///   · 「我给他转了 20」—— 含「转」，若把「转了」塞进收入词表就会翻成
  ///     收入，把一笔实打实的支出记成进账。
  /// 单靠词表判方向注定两头漏：中文的「给/发/还/借/退」全是双向动词，
  /// 方向由语序决定，不由字决定。所以改成四步，顺序不能换。
  ///
  /// ① 给出去 → 支出；② 递过来 → 收入；③ 方向词计数比大小；④ 都没有 → 支出。
  static final RegExp _giveInVerbFirst = RegExp(r'(转|发|还|退|送|借|塞|打|汇|寄)给?我');

  /// 「给我转」「给我发红包」：给/向 在前，动词在后。
  /// 窗口 8 个字：「给我发了 200 块钱红包」的动词挨着「给」，中间隔的是
  /// 「了」；窗口再大就会跨过逗号把另一句话的动词算进来。
  static final RegExp _giveInMeFirst =
      RegExp(r'(给|向|跟|冲|朝)我[^，。]{0,8}(转|发|还|退|送|塞|借|打|汇|寄|包)');

  /// 「转账给我」「红包给我」：动词在前、给我在后。
  ///
  /// 【为什么单列一条】上面两条都要求「我」紧贴动词，而中文把「给我」
  /// 放到句尾也极常见。漏了它，「张三转账给我 200」会因为只命中「转账」
  /// 而被当成一笔支出 —— 方向反了，账面上还多扣一次钱。
  static final RegExp _giveInAfter = RegExp(r'(转账|红包|钱|款)[^，。]{0,4}给我');

  /// 收红包：动词在前、「红包」在后，中间被金额或量词断开。
  ///
  /// 【V48 为什么单列一条】词表里放的是「领红包」「收红包」这种连写，
  /// 而这句话在中文里几乎不会连着说 —— 钱数总插在中间：
  /// 「领了 15 块钱红包」「抢到 8 块红包」「收了个 200 的红包」。三个连写
  /// 词一个都命中不了，两张方向词表也都是 0，按缺省落成支出 —— 收进 15 块
  /// 被记成花掉 15 块，月底两头都对不上。
  ///
  /// 动词集合里刻意不放「发」「送」：那是给出去，由 _expenseCues 的
  /// 「发红包」与 _giveOut 的「给 + 谁 + 发」两处兜住。
  static final RegExp _redPacketIn =
      RegExp(r'(领|收|抢|接|得)[了到着过取]?[^，。]{0,10}红包');

  /// 给出去的句式：给/替/帮 + 别人 + 动词。
  ///
  /// 【为什么字类里要排掉「我」】「给我转」也是「给 + 我 + 动词」，但那是
  /// 别人给「我」，方向相反。排掉「我」这一条句式就自然不命中，第 ② 步
  /// 才接得住。这也正是「我给他转了 20」与「给我转了 20」只差一个字、
  /// 方向却相反的原因 —— 不能靠词表，只能靠这两种句式分开认。
  static final RegExp _giveOut =
      RegExp(r'(给|替|帮)[^，。我]{0,6}(转|发|还|退|送|塞|借|打|汇|寄|付)');

  /// 「给我 20 块钱」「20 块现金给我」：递过来的东西是钱，没有动词。
  ///
  /// 【V52 为什么单列一条】「我朋友给我 20 块钱现金，给我的」这句话里
  /// 一个双向动词都没有：没有「转」「发」「还」，只有「给」。而 _giveOut
  /// 的字类特意排掉了「我」（「给我转」是别人给「我」），于是三条句式
  /// 全不命中；两张方向词表也一个词都不沾（「现金」不在表里，「给」不在
  /// 表里），计数 0 : 0，缺省落成支出 —— 朋友塞过来 20 块被记成花掉 20 块。
  ///
  /// 两条都要求「钱/块/元/现金」这几个量词或名词出现：只有「给我」两个字
  /// 太泛（「给我看看」「给我改一下」），配上钱才敢翻方向。窗口 8 个字
  /// 是为了跨过「20」「二十」「两百五十」这些数字，再长就会跨逗号。
  /// 【为什么要写「给[了过]?我」而不是「给我」】口语里助词几乎必到：
  /// 「我妈给了我五百块现金」「上月借过我三百」—— 字面上根本没有「给我」
  /// 这两个连着的字，只有「给了我」。只认「给我」等于把最常说的一种说法
  /// 漏在门外，那它还是会掉进支出。
  static final RegExp _giveInCash =
      RegExp(r'给[了过]?我[^，。]{0,8}(钱|块|元|毛|角|现金)|(钱|块|元|现金)[^，。]{0,4}给[了过]?我');

  /// 强方向词：句子里没有明确「谁给谁」时，拿它们比大小。
  ///
  /// 【为什么这里可以维护支出词表，上面那段注释却说不行】上面否掉的是
  /// 「拿支出词当方向」—— 那样「这个月花了多少」会被当成一笔支出。这里
  /// 只在句式没给出答案时才用，且是两表对打、不是单表命中，问句早就在
  /// 前面被 _strongQueryWords 拦走了，走不到这一步。
  static const List<String> _incomeCues = <String>[
    '到账', '进账', '入账', '收入', '工资', '报销', '奖金', '利息',
    '返现', '收到', '收款', '赚了', '中奖', '分红', '补贴', '礼金',
    '压岁钱', '退款成功', '已退款', '退款到账', '原路退回',
    // 「退款 59」这种只写两个字的最常见，前面几条长词都命中不了它。
    // 退款 / 退回 / 退货 三句都不会出现在掏钱的句子里，收进来安全。
    '退款', '退回', '退货',
    // 收红包 / 收礼这三句没有动词句式可依（「收」不是双向动词），只能靠词。
    '收红包', '领红包', '抢红包',
    // 「年终奖」不含「奖金」两个字（年终 + 奖），词表里放着「奖金」收不到它。
    // 这一类活的名词各写各的，只能一个个补：薪水 / 绩效 / 稿费 / 课时费。
    '年终奖', '年终', '绩效', '薪水', '月薪', '薪资', '发薪', '十三薪', '双薪',
    '稿费', '课酬', '课时费', '代课费', '劳务费', '日结',
    // 卖东西、接活：句子常写成「卖了两台旧手机 400」「稿费 300」，
    // 一个「给我」都没有，却一定是进账。
    '卖', '提成', '佣金', '外快', '兼职', '营业额', '货款', '摆摊', '出摊',
    '带货', '分成', '返佣', '分佣',
  ];

  /// 支出方向词。
  ///
  /// 【「发红包」为什么在支出这边】「红包」两个字本身指向收钱，但
  /// 「发红包」是给钱。两句都靠句式判不出来时（「发红包 200」没说谁给谁），
  /// 长词先扣一次分，两张表打平，缺省落回支出 —— 与自己掏钱的直觉一致。
  static const List<String> _expenseCues = <String>[
    '花了',
    '花',
    '付了',
    '付款',
    '支付',
    '付',
    '买了',
    '买',
    '消费',
    '支出',
    '交了',
    '缴',
    '缴费',
    '充值',
    '充',
    '预订',
    '订',
    '打车',
    '吃',
    '喝了',
    '请客',
    '代付',
    '发红包',
    '还花呗',
    '还信用卡',
    '还款',
  ];

  /// 判方向。四步顺序见上面那张表，前一步给出答案就不往下走。
  ///
  /// 【为什么给出去排在递过来前面】两句句式都能套上的句子极少，但真套上时
  /// 一定是「我给他转」这种，支出优先级更高：把支出记成收入会让月底的
  /// 账目对不上两颗数，把收入记成支出只是把进账挤进支出排行 —— 前者错得
  /// 更远。
  /// 是不是「别人递过来」的句式。转账分支也要用这一次判断 ——
  /// 「张三转账给我 200」含「转账」，可它不是我的账户间搬钱，是进账。
  static bool _giveInMatched(String text) =>
      _giveInVerbFirst.hasMatch(text) ||
      _giveInMeFirst.hasMatch(text) ||
      _giveInAfter.hasMatch(text) ||
      _redPacketIn.hasMatch(text) ||
      _giveInCash.hasMatch(text);

  static bool _isIncomeDirection(String text) {
    if (_giveOut.hasMatch(text)) return false;
    if (_giveInMatched(text)) return true;
    int income = 0;
    for (final String w in _incomeCues) {
      if (text.contains(w)) income++;
    }
    int expense = 0;
    for (final String w in _expenseCues) {
      if (text.contains(w)) expense++;
    }
    return income > expense;
  }

  /// 解析一句话，永不抛异常。
  ParsedIntent parse(String raw) {
    final String text = raw.trim();
    if (text.isEmpty) {
      return ParsedIntent(rawText: raw, type: AssistantIntentType.generalHelp);
    }

    final bool isIncome = _isIncomeDirection(text);
    final bool isExpense = !isIncome;
    final _TimeHit time = _matchTime(text);
    final int? amountCents = AmountCentsParser.tryParse(text);
    final CategoryModel? category = _matchCategory(text, isIncome: isIncome);
    // 一次算出全部命中：转帐要分清「从哪」「到哪」，只取第一个会把
    // 方向和账户一起搞反。
    final List<_AccountHit> accountHits = _matchAccounts(text);
    final AccountModel? account =
        accountHits.isEmpty ? null : accountHits.first.account;

    // 转账要两个账户。能认出的就认，认不出的槽位留空让卡片去问 ——
    // 「还花呗 800」只说了目标，「从工资卡转 500」只说了来源，都对。
    //
    // 【为什么判定要宽松】「从招行转 500 到微信」中间被金额断开，
    // 连写词表一个都命中不了。这种情况下硬判成支出，等于两笔余额都错。
    // 【递过来的钱不是转账】「张三转账给我 200」含「转账」两个字，可它是
    // 别人给我的进账，不是我在两个账户间搬钱。不排掉这一支，它会变成一张
    // 转账卡：方向记成支出，还要求用户填一个根本不存在的「转出账户」。
    final bool someoneGaveMe = !_giveOut.hasMatch(text) && _giveInMatched(text);
    if (!someoneGaveMe &&
        (_transferWords.hasMatch(text) ||
            (amountCents != null && _transferLoose.hasMatch(text)))) {
      final _TransferSides sides = _splitTransferSides(accountHits, text);
      return ParsedIntent(
        rawText: raw,
        type: AssistantIntentType.recordTransfer,
        confidence:
            amountCents != null ? ConfidenceLevel.medium : ConfidenceLevel.low,
        amountCents: amountCents,
        isExpense: true,
        accountId: sides.from?.id,
        accountName: sides.from?.name,
        isTransfer: true,
        targetAccountId: sides.to?.id,
        targetAccountName: sides.to?.name,
        occurredAtMs: time.occurredAtMs,
        note: _extractNote(
          text,
          time: time,
          categoryName: null,
          accountName: sides.any?.name,
        ),
      );
    }

    if (_cleanWords.hasMatch(text)) {
      return ParsedIntent(
        rawText: raw,
        type: AssistantIntentType.cleanTransactions,
        confidence: ConfidenceLevel.high,
        startMs: time.startMs,
        endMs: time.endMs,
      );
    }

    if (_budgetWords.hasMatch(text)) {
      return ParsedIntent(
        rawText: raw,
        type: AssistantIntentType.budgetPace,
        confidence: ConfidenceLevel.high,
        startMs: time.startMs,
        endMs: time.endMs,
      );
    }

    // 「花了多少」既是查账词也是统计词；带明确统计意图时才走 insight。
    // 只含 _queryWords 的走查账——那是用户最常干的事。
    final bool hasQueryWord = _queryWords.hasMatch(text);
    if (_insightWords.hasMatch(text) && !hasQueryWord) {
      return ParsedIntent(
        rawText: raw,
        type: AssistantIntentType.spendingInsight,
        confidence: ConfidenceLevel.high,
        categoryId: category?.id,
        categoryName: category?.name,
        startMs: time.startMs,
        endMs: time.endMs,
        keyword: _keywordOf(text, category),
      );
    }

    // 【问句优先于金额】「12 月一共支出多少」里那个 12 是月份，不是钱。
    // 只要出现强查询词、而句子里又没有 ¥/元/块 这类真正的钱记号，
    // 一律当查账。用户问一句账，账本里就多一笔流水 —— 这是最伤信任的
    // 那种 bug，宁可漏记（用户会自己再补一句），也不能凭空记。
    final bool strongQuery = _strongQueryWords.hasMatch(text);
    final bool explicitMoney = AmountCentsParser.hasExplicitMoney(text);
    if ((hasQueryWord && amountCents == null) ||
        (strongQuery && !explicitMoney)) {
      return ParsedIntent(
        rawText: raw,
        type: AssistantIntentType.queryTransactions,
        // 时间或分类任一说清就是高可信：只给「查一下」也不至于错，
        // 但卡片标题会写成「最近 30 天」，让用户一眼看出我猜了范围。
        confidence: (category != null || time.startMs != null)
            ? ConfidenceLevel.high
            : ConfidenceLevel.medium,
        categoryId: category?.id,
        categoryName: category?.name,
        accountId: account?.id,
        accountName: account?.name,
        startMs: time.startMs,
        endMs: time.endMs,
        keyword: _keywordOf(text, category),
      );
    }

    if (amountCents != null) {
      final ConfidenceLevel confidence;
      if (category != null) {
        confidence = ConfidenceLevel.high;
      } else if (account != null) {
        confidence = ConfidenceLevel.medium;
      } else {
        confidence = ConfidenceLevel.medium;
      }
      return ParsedIntent(
        rawText: raw,
        type: AssistantIntentType.recordTransaction,
        confidence: confidence,
        amountCents: amountCents,
        isExpense: isExpense,
        categoryId: category?.id,
        categoryName: category?.name,
        accountId: account?.id,
        accountName: account?.name,
        occurredAtMs: time.occurredAtMs,
        note: _extractNote(
          text,
          time: time,
          categoryName: category?.name,
          accountName: account?.name,
        ),
      );
    }

    return ParsedIntent(
      rawText: raw,
      type: AssistantIntentType.generalHelp,
      confidence: ConfidenceLevel.low,
      startMs: time.startMs,
      endMs: time.endMs,
    );
  }

  // ── 实体匹配 ───────────────────────────────────────────────────────────

  /// 分类名的口语同义词（V31）。
  ///
  /// 【为什么必须有一张表】预置分类名是书面词：「餐饮」「交通」。用户嘴里
  /// 说的是「吃了碗面」「打车」——一个「餐饮」两个字都没提，字面匹配必然
  /// 落空，卡片就一路挂着「未分类」。这不是解析器不够聪明，是词表缺一层。
  ///
  /// 【为什么按分类名做 key 而不是按 id】这张表要能跟着用户自己改的名字走：
  /// 用户把「餐饮」改成「吃饭」，key 匹配不上，字面匹配那一层就会先命中，
  /// 表整个失效但不会认错 —— 失效退回「让用户自己选」，认错才会记错账。
  static const Map<String, List<String>> _categorySynonyms = kCategorySynonyms;

  /// 进食动词。命中一个，后面跟着的那个实字就是一顿饭。
  ///
  /// 【为什么靠动词而不是继续扩名词表】中文餐食名是「主料 + 主食」自由拼的：
  /// 鸭腿饭、牛肉面、排骨汤、鸡蛋灌饼。名词表永远差一个 —— 报了「鸭腿饭」，
  /// 下回还有「卤肉饭」「叉烧饭」。但句子里那个动词极稳：说到吃、喝、啃，
  /// 宾语就是吃的，不需要认识它叫什么。
  static final RegExp _eatingVerbs =
      RegExp(r'吃|喝|啃|嚼|品尝|尝了|点了|叫了|来碗|来份|来一杯|来一斤');

  /// 「吃」开头但不是吃的词。这类词后面也不会跟着金额，防的是
  /// 「这单吃亏」误落餐饮。
  static const List<String> _eatingFalseWords = <String>[
    '吃亏',
    '吃惊',
    '吃力',
    '吃苦',
    '吃香',
    '吃紧',
    '喝彩',
  ];

  /// 动词与宾语之间的量词虚词，跳过它们才找得到实物。
  ///
  /// 「吃了碗面」的动词和面隔着「了碗」两个字，只看紧邻那个字必然落空。
  static const String _eatingSkipChars = '了过着的个碗份杯瓶袋盒根串笼盘两二三四五六七八九十半大小';

  /// 动词和宾语之间最多看几个字。超了就不是动宾结构了。
  static const int _eatingWindow = 8;

  /// 构词后缀 → 分类名。
  ///
  /// 【词表之外的第二条腿】「皮蛋瘦肉粥」「香辣鸡腿堡」这种词穷举不完，
  /// 但尾巴是稳定的：「饭」「粥」「堡」几乎只出现在餐食里。只收最安全的
  /// 几个后缀，宁少不多 —— 后缀错一次是记错分类，漏一次只是让用户点一下。
  static const Map<String, List<String>> _categorySuffixes =
      <String, List<String>>{
    '餐饮': <String>['饭', '粥', '堡', '披萨', '便当', '小吃', '米粉', '米线'],
  };

  /// 带这些词的后缀不是吃的。「饭圈」是追星，「饭卡」是充值。
  ///
  /// 按整词排除，不是按后缀排除：命中排除词时只是这一处不算，
  /// 句子里别处还有「饭」照样认。
  static const List<String> _categorySuffixRejects = <String>[
    '饭圈',
    '饭卡',
    '饭票',
    '饭煲',
    '饭盒',
    '饭桌',
    '饭堂',
    '城堡',
  ];

  /// 分类名直接子串匹配，最长者优先。
  ///
  /// 【为什么不看类型就排除】「孩子学费」既是支出分类也可能被用户建成收入，
  /// 先按方向筛能少认错，但筛完没命中就退回全表——认对一个总比认不出强。
  ///
  /// 【八层顺序不能换】① 同名 + 同方向 → ② 同名 → ③ 同义词 + 同方向
  /// → ④ 品牌 → ⑤ 进食动词 → ⑥ 构词后缀 → ⑦ 特征词 → ⑧ 同义词不分方向。
  ///
  /// 【④ 品牌为什么排在同义词后面】「蜜雪冰城」是确定指向（这家店只卖现制
  /// 饮品），比「奶茶」这种模糊品类词更硬。可它仍让位给 ③：用户明写了
  /// 「餐饮」两个字，就不该被一个品牌名翻案。放在 ⑤⑥ 之前是因为品牌是
  /// 词汇证据，比「句子结构推出来的」更直接。
  ///
  /// 【⑤⑥ 为什么夹在中间】它们靠句子结构而不是词汇表，比「猜一个同义词」
  /// 更接近确定性，但又不如明写的分类名 —— 用户说了「餐饮」两个字，
  /// 那就是餐饮，句子里恰好有个「吃」也不该翻案。
  ///
  /// 【⑦ 特征词为什么排在动词和后缀之后】「小火锅」「鸡排」「挂号费」这类
  /// 词是分类的代表性名词，但它们不带句子结构也没有品牌那么唯一。排在这
  /// 里是取舍：前面的层都能给出结论时不该被它翻案，前面全落空时它比什么都
  /// 强。「吃了鸡排」会先在 ⑤ 命中餐饮，走不到这一层，结论一样。
  ///
  /// 【⑧ 为什么留到最后，而且只在支出方向放行】不分方向的同义词是最后
  /// 一根稻草，但它只会往下拽：这张表里一条收入分类都没有，于是收入句里
  /// 任何命中都是把「卖了 200」「收了 200」记成餐饮或购物。V47 起这一层
  /// 加一道方向门 —— 判成收入时直接跳过，宁可「未分类」让用户点一下，
  /// 也不能给一笔进账挂上花出去的那一类。
  CategoryModel? _matchCategory(String text, {required bool isIncome}) {
    final CategoryType wanted =
        isIncome ? CategoryType.income : CategoryType.expense;
    for (final CategoryModel c in _categories) {
      if (c.type == wanted && text.contains(c.name)) return c;
    }
    // 【V52 删掉的那一轮】这里原本还有一轮「不分方向按名匹配」：
    // 只要句子里出现某个分类名就直接返回，不管它是收入类还是支出类。
    // 它带来的正是用户截图里那两条怪账 ——「其他收入 −￥20.00」：方向判成
    // 支出，分类却是收入分类，一条记录两头互相打脸。分类名撞上句子的概率
    // 本来就不低（「红包」既是分类名也是场景词），跨方向那一轮等于把方向
    // 判定结果当场作废。宁可留空让用户点一下，也不能给出自相矛盾的一条。
    for (final MapEntry<String, List<String>> entry
        in _categorySynonyms.entries) {
      if (!_containsAnyWord(text, entry.value)) continue;
      for (final CategoryModel c in _categories) {
        if (c.type == wanted && c.name == entry.key) return c;
      }
    }
    final CategoryModel? byBrand = _matchByBrand(text, wanted);
    if (byBrand != null) return byBrand;
    final CategoryModel? byVerb = _matchByEatingVerb(text, wanted);
    if (byVerb != null) return byVerb;
    final CategoryModel? bySuffix = _matchBySuffix(text, wanted);
    if (bySuffix != null) return bySuffix;
    final CategoryModel? byCue = _matchByCue(text, wanted);
    if (byCue != null) return byCue;
    // 【V52 删掉的第二个跨方向兜底】这里原本还有一段：支出句子的同义词
    // 一条都对不上方向时，再不分方向扫一遍同义词表。它和上面那段删掉的
    // 「按名匹配」是同一个毛病 ——「我发红包发了 20」里的「红包」只在
    // 「其他收入」的同义词表里，于是分类给出收入、方向判成支出，流水页
    // 上就出现「其他收入 −￥20.00」。分类宁缺勿错：留空用户点一下就好，
    // 自相矛盾的一条要用户自己去想是哪儿错了。
    return null;
  }

  /// 连锁品牌 → 分类。
  ///
  /// 【为什么只认表里的牌子】品牌名是实体名，两个字以上的中文串撞到
  /// 普通句子的概率极低。不做「像品牌」的猜测（比如见到「XX 鸡排」就归
  /// 餐饮）——那等于把分类交回给品类词，而这层存在的意义正是补品类词
  /// 管不到的地方。
  ///
  /// 【为什么还要过一遍分类表】brand_lexicon 给的是分类**名字**，用户可能
  /// 把「餐饮」改名成「吃饭」或者删掉。名字对不上就当真没分类，宁可空白
  /// 也不硬塞一个 id 进账本。
  CategoryModel? _matchByBrand(String text, CategoryType wanted) {
    final String? key = brandCategoryOf(text);
    if (key == null) return null;
    // 【V52 不再跨方向返回】原来这里在方向对不上时还会按名字硬认一个。
    // 后果和 _matchCategory 里删掉的那两轮一样：品牌/特征词给出的分类
    // 方向与这一笔相反时，卡片上就是「收入分类 + 支出金额」。对不上就
    // 当没认出来，让用户点一下。
    return _categoryNamed(wanted, key);
  }

  /// 分类特征词 → 分类。
  ///
  /// 【它补的是词表补不完的那部分】用户说「今天去吃了顿小火锅」「加了 200
  /// 油费」「挂号费 15」——小火锅、油费、挂号费都不在 kCategorySynonyms 里，
  /// 但每一个都足以说明这钱花在哪一类。品牌的思路是「认店」，这一层的思路
  /// 是「认物」。
  ///
  /// 【误判代价】特征词比品牌泛，撞到别的句子的概率高一些（「皮肤」既可指
  /// 游戏皮肤也可指护肤品）。所以它排在动词和后缀之后：句子已经说清楚了的
  /// 时候不让它插嘴。真判错了用户在卡片上改一下，比整条不记强。
  CategoryModel? _matchByCue(String text, CategoryType wanted) {
    final String? key = cueCategoryOf(text);
    if (key == null) return null;
    // 同上：方向对不上的分类不返回，见 _matchByBrand 的注释。
    return _categoryNamed(wanted, key);
  }

  /// 「吃 / 喝 + 实物」→ 餐饮。
  ///
  /// 【只认动词后窗口内第一个实字】不需要知道那是什么东西：动词已经
  /// 把它定成吃的了。窗口内先撞上数字就退出 —— 「吃了 50」只说了花多少，
  /// 没说是吃的什么，这时候认餐饮是猜，不如挂着让用户点一下。
  CategoryModel? _matchByEatingVerb(String text, CategoryType wanted) {
    if (wanted != CategoryType.expense) return null;
    final CategoryModel? food = _categoryNamed(wanted, '餐饮');
    if (food == null) return null;
    for (final RegExpMatch m in _eatingVerbs.allMatches(text)) {
      if (_hitsFalseWord(text, m.start, m.end)) continue;
      int i = m.end;
      final int stop =
          i + _eatingWindow > text.length ? text.length : i + _eatingWindow;
      while (i < stop) {
        final String ch = text[i];
        i++;
        if (ch.trim().isEmpty || _eatingSkipChars.contains(ch)) continue;
        if (_eatingDigits.hasMatch(ch)) break;
        return food;
      }
    }
    return null;
  }

  /// 「…饭 / …粥 / …堡」→ 餐饮。
  ///
  /// 【为什么还要后缀这一层】动词层管的是「吃了个什么」；可用户也常说
  /// 「鸭腿饭 50」，一个动词都没有。后缀是这时唯一还站得住的证据。
  CategoryModel? _matchBySuffix(String text, CategoryType wanted) {
    if (wanted != CategoryType.expense) return null;
    for (final MapEntry<String, List<String>> entry
        in _categorySuffixes.entries) {
      final CategoryModel? c = _categoryNamed(wanted, entry.key);
      if (c == null) continue;
      for (final String suffix in entry.value) {
        int at = text.indexOf(suffix);
        while (at >= 0) {
          if (!_hitsRejectAt(text, at, suffix.length)) return c;
          at = text.indexOf(suffix, at + 1);
        }
      }
    }
    return null;
  }

  CategoryModel? _categoryNamed(CategoryType type, String name) {
    for (final CategoryModel c in _categories) {
      if (c.type == type && c.name == name) return c;
    }
    return null;
  }

  /// [start, end) 这段动词是不是「吃亏 / 喝彩」这类假词的一部分。
  static bool _hitsFalseWord(String text, int start, int end) {
    for (final String w in _eatingFalseWords) {
      int i = text.indexOf(w);
      while (i >= 0) {
        if (i <= end && i + w.length > start) return true;
        i = text.indexOf(w, i + 1);
      }
    }
    return false;
  }

  /// 这个后缀出现的位置是不是被排除词罩着（「饭圈」「饭卡」）。
  static bool _hitsRejectAt(String text, int at, int length) {
    for (final String w in _categorySuffixRejects) {
      int i = text.indexOf(w);
      while (i >= 0) {
        if (i <= at + 1 && i + w.length >= at + length - 1) return true;
        i = text.indexOf(w, i + 1);
      }
    }
    return false;
  }

  /// 撞上阿拉伯数字就说明动词后面跟着的是钱，不是吃的。
  ///
  /// 【只拦阿拉伯数字】「吃了两碗面」是完完整整的一句话，把「两」也当
  /// 终止符会让它认不出来；而「吃了 50」里的 50 是金额，必须在这里收住，
  /// 否则它会滑到后面任何一个字上去，把一个纯金额句认成一顿饭。
  static final RegExp _eatingDigits = RegExp(r'[0-9]');

  static bool _containsAnyWord(String text, List<String> words) {
    for (final String word in words) {
      if (text.contains(word)) return true;
    }
    return false;
  }

  /// 账户的口语别名（V31）。
  ///
  /// 账户名是完整的「微信钱包」「招商银行」，用户嘴上只说「微信」「招行」。
  /// 别名按账户名的**关键字**做 key，不按 id：用户把账户改名之后，
  /// 关键字对不上就整条失效，退回让用户在卡片上点 —— 失效可以，认错不行。
  static const Map<String, List<String>> _accountSynonyms = kAccountSynonyms;

  /// 找出句子里提到的全部账户，按出现位置排序。
  ///
  /// 【为什么不能只返回第一个】「从招行转 500 到微信」两个都命中，
  /// 只看第一个就永远不知道谁是转出、谁是转入。
  List<_AccountHit> _matchAccounts(String text) {
    final List<_AccountHit> hits = <_AccountHit>[];

    void consider(AccountModel a, int index) {
      if (index < 0) return;
      for (final _AccountHit existing in hits) {
        if (existing.account.id == a.id) return;
      }
      hits.add(_AccountHit(account: a, index: index));
    }

    for (final AccountModel a in _accounts) {
      if (a.name.isEmpty) continue;
      consider(a, text.indexOf(a.name));
    }

    // 全名一个都没命中，才走别名。放在后面是为了让「微信钱包」
    // 永远优先于「微信」这个更短的关键字。
    if (hits.isEmpty) {
      for (final MapEntry<String, List<String>> entry
          in _accountSynonyms.entries) {
        final List<String> words = entry.value;
        int best = -1;
        for (final String w in words) {
          final int at = text.indexOf(w);
          if (at >= 0 && (best < 0 || at < best)) best = at;
        }
        if (best < 0) continue;
        for (final AccountModel a in _accounts) {
          if (a.name.contains(entry.key)) consider(a, best);
        }
      }
    }

    hits.sort((_AccountHit a, _AccountHit b) => a.index.compareTo(b.index));
    return hits;
  }

  /// 把命中拆成「从哪」「到哪」。
  ///
  /// 判定只靠位置：「到」「给」之后的那个是目标，之前的是来源。
  /// 只命中一个时，看它落在「到/给」之前还是之后 —— 「转给招行」是目标，
  /// 「从招行转」是来源，同一个账户名，方向完全相反。
  _TransferSides _splitTransferSides(List<_AccountHit> hits, String text) {
    if (hits.isEmpty) return const _TransferSides();
    if (hits.length >= 2) {
      return _TransferSides(from: hits.first.account, to: hits.last.account);
    }
    final AccountModel only = hits.first.account;
    final int at = hits.first.index;
    final int toMark = _indexOfAny(text, const <String>['到', '给', '进']);
    if (toMark >= 0 && at > toMark) {
      return _TransferSides(to: only);
    }
    final int fromMark = text.indexOf('从');
    if (fromMark >= 0 && at > fromMark) {
      return _TransferSides(from: only);
    }
    // 说不清方向的（「还款招商银行」），按目标处理：钱确实是往那边去的。
    return _TransferSides(to: only);
  }

  static int _indexOfAny(String text, List<String> marks) {
    int best = -1;
    for (final String m in marks) {
      final int at = text.indexOf(m);
      if (at >= 0 && (best < 0 || at < best)) best = at;
    }
    return best;
  }

  /// 查账时的自由关键词：没匹配上分类，就把「吃」「打车」这类词留下来。
  ///
  /// 不做分词（没有词典，分出来都是垃圾），只把已知的路由词与数量词剔掉，
  /// 剩下的短词交给 DAO 做备注模糊匹配。
  String? _keywordOf(String text, CategoryModel? category) {
    if (category != null) return null;
    String s = text;
    s = s.replaceAll(_transferWords, ' ');
    s = s.replaceAll(_queryWords, ' ');
    s = s.replaceAll(_strongQueryWords, ' ');
    s = s.replaceAll(_insightWords, ' ');
    s = s.replaceAll(_cleanWords, ' ');
    s = s.replaceAll(_budgetWords, ' ');
    // 时间词与「支出/收入」也是壳：留着它，卡片标题会变成「支出 / 本月」
    // 这种自己跟自己重复的东西。剥干净之后没剩下，就用兜底标题。
    s = s.replaceAll(
      RegExp(r'本月|这个月|这月|当月|上个月|上月|本周|这周|上周|今年|本年|去年|'
          r'大前天|前天|昨天|昨日|今天|今日|刚才|刚刚'),
      ' ',
    );
    s = s.replaceAll(RegExp(r'[0-9]+(\.[0-9]+)?[个笔条块元]?'), ' ');
    s = s.replaceAll(RegExp(r'支出|收入|收支|花费|总额|一共|总共|合计'), ' ');
    s = s.replaceAll(RegExp(r'[，。！？、,.!?\s]+'), ' ').trim();
    if (s.length < 2) return null;
    if (s.length > 12) return null;
    return s;
  }

  /// 备注：把金额、时间、分类、账户都抠掉，剩下的就是人话。
  String _extractNote(
    String text, {
    required _TimeHit time,
    required String? categoryName,
    required String? accountName,
  }) {
    String s = text;
    if (time.consumed != null) s = s.replaceFirst(time.consumed!, ' ');
    if (categoryName != null) s = s.replaceFirst(categoryName, ' ');
    if (accountName != null) s = s.replaceFirst(accountName, ' ');
    s = s.replaceAll(
        RegExp(r'(记一笔|记账|帮我记|帮记|记一下|花了|花|付了|付|买了|买|用了|消费了|消费|支出|收入|收到|进账)'),
        ' ');
    s = s.replaceAll(
      RegExp(r'[0-9]+(\.[0-9]+)?\s*(块钱|塊錢|块|元|圆|圓|万|萬|k|K|w|W)?'),
      ' ',
    );
    s = s.replaceAll(
      RegExp(r'[零〇一壹二两贰三叁四肆五伍六陆七柒八捌九玖十拾百佰千仟半]{1,12}\s*(块钱|块|元|圆)?'),
      ' ',
    );
    s = s.replaceAll(RegExp(r'[，。！？、,.!?\s]+'), ' ').trim();
    if (s.length > 24) s = s.substring(0, 24);
    return s;
  }

  // ── 时间 ───────────────────────────────────────────────────────────────

  /// 认时间。
  ///
  /// 返回里同时给出两套值：单日（occurredAtMs，记账用）与区间
  /// （startMs/endMs，查账用）。二者从同一处算出来，才不会出现
  /// 「记到昨天」但「查的是今天」这种自相矛盾。
  _TimeHit _matchTime(String text) {
    final DateTime now = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final DateTime today = DateTime(now.year, now.month, now.day);
    final int todayMs = today.millisecondsSinceEpoch;

    String? consumed;
    String? label;
    int? occurredAtMs;
    int? startMs;
    int? endMs;

    // 顺序：长词在前。大前天 ⊃ 前天 ⊃ 今天，反过来判就永远命中「今天」。
    const List<List<String>> dayWords = <List<String>>[
      <String>['大前天', '-3'],
      <String>['前天', '-2'],
      <String>['昨天', '-1'],
      <String>['昨日', '-1'],
      <String>['今天', '0'],
      <String>['今日', '0'],
      <String>['刚才', '0'],
      <String>['刚刚', '0'],
    ];
    for (final List<String> pair in dayWords) {
      if (!text.contains(pair[0])) continue;
      final int offset = int.parse(pair[1]);
      final DateTime day = today.add(Duration(days: offset));
      occurredAtMs = day.millisecondsSinceEpoch;
      startMs = occurredAtMs;
      endMs = occurredAtMs + 86400000 - 1;
      consumed = pair[0];
      label = offset == 0
          ? '今天'
          : (offset == -1 ? '昨天' : (offset == -2 ? '前天' : '大前天'));
      break;
    }

    if (occurredAtMs == null) {
      // 显式日期：11月3日 / 11月3号 / 2026年11月3日
      final RegExpMatch? md =
          RegExp(r'(?:(\d{4})年)?(\d{1,2})月(\d{1,2})[日号]').firstMatch(text);
      if (md != null) {
        final int year =
            md.group(1) != null ? int.parse(md.group(1)!) : now.year;
        final int month = int.parse(md.group(2)!);
        final int day = int.parse(md.group(3)!);
        final DateTime d = DateTime(year, month, day);
        occurredAtMs = d.millisecondsSinceEpoch;
        startMs = occurredAtMs;
        endMs = occurredAtMs + 86400000 - 1;
        consumed = md.group(0);
        label = '${month}月${day}日';
      }
    }

    if (occurredAtMs == null) {
      // 整月：本月 / 这个月 / 上个月 / 11月
      final DateTime thisMonth = DateTime(now.year, now.month);
      final DateTime lastMonth = DateTime(now.year, now.month - 1);
      final DateTime nextMonth = DateTime(now.year, now.month + 1);
      if (text.contains('本月') ||
          text.contains('这个月') ||
          text.contains('这月') ||
          text.contains('当月')) {
        startMs = thisMonth.millisecondsSinceEpoch;
        endMs = nextMonth.millisecondsSinceEpoch - 1;
        consumed = '本月';
        label = '本月';
      } else if (text.contains('上个月') || text.contains('上月')) {
        startMs = lastMonth.millisecondsSinceEpoch;
        endMs = thisMonth.millisecondsSinceEpoch - 1;
        consumed = text.contains('上个月') ? '上个月' : '上月';
        label = '上个月';
      } else {
        final RegExpMatch? m = RegExp(r'(\d{1,2})月').firstMatch(text);
        if (m != null) {
          final int month = int.parse(m.group(1)!);
          final DateTime start = DateTime(now.year, month);
          startMs = start.millisecondsSinceEpoch;
          endMs = DateTime(now.year, month + 1).millisecondsSinceEpoch - 1;
          consumed = m.group(0);
          label = '${month}月';
        }
      }
    }

    if (occurredAtMs == null && startMs == null) {
      final DateTime thisWeekStart =
          today.subtract(Duration(days: today.weekday - 1));
      if (text.contains('本周') || text.contains('这周') || text.contains('这礼拜')) {
        startMs = thisWeekStart.millisecondsSinceEpoch;
        endMs = startMs + 7 * 86400000 - 1;
        consumed = '本周';
        label = '本周';
      } else if (text.contains('上周') || text.contains('上礼拜')) {
        final DateTime prev = thisWeekStart.subtract(const Duration(days: 7));
        startMs = prev.millisecondsSinceEpoch;
        endMs = startMs + 7 * 86400000 - 1;
        consumed = '上周';
        label = '上周';
      } else if (text.contains('今年') || text.contains('本年')) {
        startMs = DateTime(now.year).millisecondsSinceEpoch;
        endMs = DateTime(now.year + 1).millisecondsSinceEpoch - 1;
        consumed = '今年';
        label = '今年';
      } else if (text.contains('去年')) {
        startMs = DateTime(now.year - 1).millisecondsSinceEpoch;
        endMs = DateTime(now.year).millisecondsSinceEpoch - 1;
        consumed = '去年';
        label = '去年';
      }
    }

    return _TimeHit(
      occurredAtMs: occurredAtMs ?? todayMs,
      startMs: startMs,
      endMs: endMs,
      label: label,
      consumed: consumed,
    );
  }
}

/// 一个账户在句子里的位置。发给 [LocalRuleParser._splitTransferSides] 用。
class _AccountHit {
  const _AccountHit({required this.account, required this.index});

  final AccountModel account;
  final int index;
}

/// 转账的两端。认不出就留 null，让卡片去问。
class _TransferSides {
  const _TransferSides({this.from, this.to});

  final AccountModel? from;
  final AccountModel? to;

  /// 备注清理用：不管哪一端，名字都要从备注里抠掉。
  AccountModel? get any => from ?? to;
}

class _TimeHit {
  const _TimeHit({
    required this.occurredAtMs,
    this.startMs,
    this.endMs,
    this.label,
    this.consumed,
  });

  /// 记账落在哪一天（毫秒）。默认今天。
  final int occurredAtMs;

  /// 查账区间的起止。只有说了范围才有值。
  final int? startMs;
  final int? endMs;

  /// 人话标签（'本月' / '昨天'），查账卡标题用。
  final String? label;

  /// 被认掉的那段原文。备注要去掉它，否则「昨天午饭 20」的备注会剩「昨天」。
  final String? consumed;
}

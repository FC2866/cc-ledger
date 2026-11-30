import 'package:flutter/foundation.dart';

import '../../../transactions/data/models/account_model.dart';
import '../../../transactions/data/models/category_model.dart';
import '../../../transactions/domain/brand_lexicon.dart';
import '../../../transactions/domain/lexicon_synonyms.dart';
import '../capture_lexicon.dart';
import '../models/capture_candidate.dart';

/// 从一屏支付文案里抽出「一笔账」。
///
/// 【三条硬规则】
/// 1. 金额只走整数：文本里的 `28.50` 拆成 28 与 50 两段整数，
///    `28 * 100 + 50`。全程不出现 double，也不出现 `double.parse * 100`。
/// 2. 认不出金额就不出草稿（返回 null）。宁可漏一条，不能凭空造一笔。
/// 3. 分类/账户猜不出来就留空，由界面兜底成用户设的默认值或让用户点。
///
/// 【阶段二补的四件事】
/// - 金额分层：强成交锚点（实付款/支付成功）优先，其次是弱合计锚点，
///   最后才退回「第一个像金额的东西」；原价/券前/分期这类标签附近的分金额
///   在整个搜索过程中排除。
/// - 场景否决：购物车、详情页、订单确认页（待付款/立即支付/去结算）不出草稿；
///   退款过程页不出草稿，退款到账页按收入出草稿。
/// - 平台画像：包名推平台名与分类倾向，填进草稿。
/// - 备注提炼：优先取「商户/店铺/商品」标签后面的那段字，其次才抹词兜底。
class CaptureTextParser {
  const CaptureTextParser({
    required List<CategoryModel> categories,
    required List<AccountModel> accounts,
    this.packageName = '',
    this.payOnly = true,
  })  : _categories = categories,
        _accounts = accounts;

  final List<CategoryModel> _categories;
  final List<AccountModel> _accounts;

  /// 来源包名。用来推平台画像，也用来在「只记付款」模式下认源头。
  final String packageName;

  /// 「只记微信 / 支付宝的付款」：这两个 App 里的转账、红包、收款码、
  /// 提现整类不记。
  ///
  /// 【为什么源头白名单不在这里判】白名单是纯包名判断，判得比文案早，
  /// 放在引擎里（[AutoCaptureEngine.interpret]）能顺带把「模拟捕获」的
  /// 例外写在一处；这里只管「同一个 App 里哪一屏算消费」。
  final bool payOnly;

  /// 带货币符号的金额：￥28.50 / ¥ 28.5 / $ 12。
  /// 【小数位放到 4 位】OCR 与网页文本里出现过「10.8800」这种尾巴，
  /// 只允许两位小数的正则会把整行漏掉 —— 真机上红薯那一单因此取不到钱。
  /// 多出来的位在 centsOfDecimal 里按第二位截断（10.8800 → 1088）。
  static final RegExp _symbolAmount =
      RegExp(r'[¥￥$]\s*([0-9]{1,7}(?:\.[0-9]{1,4})?)');

  /// 「28.50元」「12 元」这种写法。
  static final RegExp _yuanAmount =
      RegExp(r'([0-9]{1,7}(?:\.[0-9]{1,4})?)\s*元');

  /// 兜底：独立出现的两位小数。排除「10:30」这类时间（有时分号）。
  static final RegExp _plainAmount = RegExp(
    r'(?<![0-9:.])([0-9]{1,7}\.[0-9]{2})(?![0-9:%])',
  );

  /// 带负号的金额：「-38.16」。淘宝账单详情页把支出写成负数。
  ///
  /// 【为什么单独一条而不是放开 _plainAmount 的 lookbehind】放开之后
  /// 「10:30-12:00」这类时间区间会把 12.00 当成一笔，而负号金额本身
  /// 只出现在账单详情，单独一条能把影响面压到最小。金额一律取正值，
  /// 是收是支由方向词决定。
  static final RegExp _signedAmount = RegExp(
    r'(?<![0-9:.])\s?-\s?([0-9]{1,7}(?:\.[0-9]{1,4})?)(?![0-9:%])',
  );

  /// 时间与日期片段。抽金额前先整段抹掉，「10:30」「2026-12-05」里的数字
  /// 都长得像金额，而它们出现得比金额还密。
  static final RegExp _noise = RegExp(
    r'[0-9]{1,2}:[0-9]{2}(?::[0-9]{2})?'
    r'|[0-9]{4}[-/年][0-9]{1,2}[-/月][0-9]{1,2}日?'
    r'|[0-9]{1,2}月[0-9]{1,2}日'
    r'|尾号\s*[0-9]{3,4}'
    // 【必须带前后岗哨】四位以上的连续数字常是订单号/尾号，但「2999.00」
    // 这种四位数金额也长得一样。要求它不是小数的一部分，否则一千块以上的
    // 金额会被整段抹掉，解析直接返回 null —— 这是最贵的一种漏。
    r'|(?<![0-9.])[0-9]{4,}(?![0-9.])'
    r'|[0-9]+(?:\.0+)?%'
    r'|[0-9]+\s*\*\s*[0-9]+'
    r'|x\s*[0-9]+'
    r'|第\s*[0-9]+\s*[期件单笔]',
    caseSensitive: false,
  );

  /// 零元占位符：「¥O」「￥o」「¥0」。
  ///
  /// 【为什么大写 O 也要认】先用后付订单页上那个 0 常常是图标或圆码，
  /// 文字树里会变成字母 O。「实付:¥O」若不认，后面的正则会在别处抓一个
  /// 数回来 —— 红薯那单被弹成 ¥2.72、烤鸭被弹成 ¥1.31，都是从这儿开始的。
  static final RegExp _zeroGlyph = RegExp(r'([¥￥$])\s*[OoＯ〇]');

  /// 文本清洗的唯一入口：抹掉时间/日期/长连号，把 0 元占位符统一成「¥0」。
  ///
  /// 【为什么必须只有这一个入口】原来每个取金额的函数各自 `replaceAll(
  /// _noise, ' ')`，谁漏一次谁就多认一个假金额。收进一处之后，「先清再算」
  /// 变成结构上的保证，不用靠每个函数记得。
  static String _sanitize(String raw) {
    // 符号与数字之间常有空格（『¥ 10.88』『￥ 0』）：先贴着，
    // 否则 _symbolAmount 的 `\\s*` 虽然吃得下，零元占位符那条只认紧邻。
    String text = raw.replaceAllMapped(
      RegExp(r'([¥￥$])\s+'),
      (Match m) => m.group(1)!,
    );
    text = text.replaceAllMapped(_zeroGlyph, (Match m) => '${m.group(1)}0');
    return text.replaceAll(_noise, ' ');
  }

  /// 品牌名与它自带的方向词。
  ///
  /// 【为什么必须单列一条】「微信支付 收款到账 ￥200」这一行里，「支付」在
  /// 第 3 个字、「收款」在第 6 个字 —— 按「谁在前面按谁算」会判成支出，
  /// 于是用户收到 200 块被记成一笔 200 块的支出。两次都错。
  /// 品牌名不是方向信息，判方向之前先整段抹掉。
  static final RegExp _brandNoise = RegExp(
    r'微信支付|微信收款|支付宝|云闪付|银联|Apple\s*Pay|美团支付|京东支付|抖音支付|花呗|余额宝',
  );

  /// 支出方向的词。命中即判支出。
  static const List<String> _expenseWords = <String>[
    '支付',
    '付款',
    '消费',
    '扣款',
    '已付',
    '支出',
    '转出',
    '付款成功',
    '交易成功',
    '已扣',
    '买单',
    '扫码付',
    '实付',
    '交易',
  ];

  /// 收入方向的词。
  static const List<String> _incomeWords = <String>[
    '收款',
    '收入',
    '到账',
    '入账',
    '退款',
    '已退',
    '返现',
    '红包',
    '转入',
  ];

  /// 明显不是本次支付的片段。整段命中的候选直接丢。
  static const List<String> _noiseWords = <String>[
    '余额宝收益',
    '优惠券',
    '立减金',
    '积分',
    '额度',
    '可用余额',
    '账单日',
    '免密支付',
    '支付设置',
    '验证码',
    '安全提示',
    '免密',
    '支付限额',
  ];

  /// 过程态：页面停在这几个词上，说明这一笔正在付，还没成。
  ///
  /// 【为什么要单列一张表】kPendingWords 管的是「还没开始付」（待付款、
  /// 去结算），这张表管的是「正在付」。两者的处置一样（整页否决），
  /// 但混在一张表里会让 kPendingWords 的含义变糊 —— 前者还能被
  /// 先用后付放行，后者不该放行。
  static const List<String> kInFlightWords = <String>[
    '支付中',
    '付款中',
    '转账中',
    '处理中',
    '等待付款',
    '等待支付',
    '请输入支付密码',
    '输入支付密码',
    '指纹验证',
    '面容验证',
    '刷脸验证',
  ];

  /// 过程态的命中判定。
  ///
  /// 【为什么不能直接 containsAnyWord】「支付中」是「支付中心」的前缀，
  /// 而「支付中心」是支付 App 首页上的一个入口，几乎每一屏都挂着它。
  /// 用朴素包含去判，等于把整类支付页全否掉。这里只在命中词的下一个字
  /// 不是「心」时才算数 —— 「处理中心」同理。
  static bool _containsInFlight(String text) {
    for (final String word in kInFlightWords) {
      int from = 0;
      while (true) {
        final int at = text.indexOf(word, from);
        if (at < 0) break;
        from = at + word.length;
        final int next = from < text.length ? text.codeUnitAt(from) : -1;
        if (next == 0x5FC3) continue; // '心'
        return true;
      }
    }
    return false;
  }

  /// 过程态里的已定局：命中说明这一屏讲的是结果，不是过程。
  ///
  /// 【只留成功与完成】失败页上一个正数都取不到，但「支付失败 ¥59.90」
  /// 的 59.90 是真实存在的字面数字 —— 靠金额层取不到正值来兜不住它。
  /// 失败态已在场景层用 kPaymentFailedWords 整页否决，这里只留「钱已经
  /// 出去了」的几种说法。
  static const List<String> kInFlightSettledWords = <String>[
    '支付成功',
    '付款成功',
    '交易成功',
    '支付完成',
    '付款完成',
  ];

  /// 支付失败页：钱没出去，整页否决。
  ///
  /// 【为什么不并进 kInFlightWords】那张表靠 `_containsInFlight` 判进行时，
  /// 「支付失败」四个字里没有进行时态，进不了那张表；它也不能留在
  /// kInFlightSettledWords 里得过且过 —— 那一层的意思是「已定局，交给
  /// 金额层去判」，可失败页上印的金额是没付出去的那个数，取到就是错账。
  static const List<String> kPaymentFailedWords = <String>[
    '支付失败',
    '付款失败',
    '交易失败',
    '扣款失败',
    '支付未成功',
  ];

  /// 结算页动作词：出现在这一屏说明订单还没生成。
  ///
  /// 【为什么要与 kPendingWords 分开】那张表把「待发货」「待收货」也算进去，
  /// 而先用后付订单在等收货阶段本来就长这样 —— 拿它否决等于永远记不上。
  /// 真正该否决的只有「还没下单」这一种，也就是这里这几个动作词。
  static const List<String> _checkoutWords = <String>[
    '提交订单',
    '立即支付',
    '立即购买',
    '去结算',
    '去支付',
    '确认支付',
    '确认付款',
    '待付款',
    '待支付',
    '未付款',
    '加入购物车',
    '继续购物',
  ];

  /// 断词在文本里最靠左出现的位置（没有则 -1）。
  static int _leadingNoiseIndex(String text) {
    int best = -1;
    for (final String w in _noiseWords) {
      final int at = text.indexOf(w);
      if (at < 0) continue;
      if (best < 0 || at < best) best = at;
    }
    return best;
  }

  /// 解析一条候选。返回 null 说明这条不该弹框。
  CaptureDraft? parse(CaptureCandidate candidate) {
    final String raw = candidate.rawText;
    if (raw.trim().isEmpty) return null;

    final String text = _sanitize(raw);
    final PlatformProfile? platform = platformOf(candidate.packageName);
    final bool shopping = isShoppingPackage(candidate.packageName) ||
        platform?.isShopping == true;
    // 严格成交模式：金额密度高、弱锚点拦不住的平台（目前只有拼多多）。
    final bool strict = platform?.strictSettlement == true;

    // 【场景否决放在最前面】购物车、商品详情、订单确认页上金额一切俱全，
    // 唯一的问题是钱还没付。等到算完金额再否决，日志里全是「解析成功但
    // 被丢掉」，排查时看不出是这条规则在起作用。
    final bool settledRefund = containsAnyWord(text, kRefundSettledWords);
    if (containsAnyWord(text, kRefundNoiseWords) && !settledRefund) return null;

    // 【只记付款：转账 / 红包 / 收款码整页否决】用户的原话是「自动记账
    // 仅支持微信和支付宝的支付，不支持微信和支付宝的转账、红包」。这几类
    // 钱确实动了，但它不是一笔消费：记成支出会把「给自己的另一张卡转 5000」
    // 变成一笔 5000 的花销，月底复盘时那一栏会莫名其妙地塌下去。
    //
    // 【为什么还要看完成态锚点】微信的付款成功页上印着「收款方：楼下便利店」，
    // 支付宝的账单详情里写着「红包抵扣 ￥5.00」—— 这些页面确实有一笔消费。
    // 页面上写着支付成功/实付款就按消费走，没有才当转账整页丢。
    //
    // 【为什么不并进 kRefundNoiseWords】那张表的意思是「这笔没成」，
    // 而转账成功是「这笔成了，但不是消费」。两种结论，两张表。
    if (payOnly &&
        !containsAnyWord(text, kStrictSettledAnchors) &&
        containsAnyWord(text, kTransferSceneWords)) {
      return null;
    }

    // 【支付失败：整页否决】这一屏的结论就是「钱没出去」。
    // 放在过程态之前，是因为失败页往往同时挂着「请重试」按钮和一组
    // 未支付的金额，让它往下走只会被金额层随手取中一个。
    if (containsAnyWord(text, kPaymentFailedWords) && !settledRefund) {
      return null;
    }

    // 【过程态：整页否决】「支付中」「付款中」「转账处理中」这些屏上金额
    // 已经印出来了，但那是「正在付」而不是「付完了」—— 无障碍会在动画
    // 每一帧上报一次，一秒钟能攒出十几条候选，每条都长得很像成功。
    // 花有谱的 TransactionRejection 把这一类单列成 pending，理由一样：
    // 过程态的金额是意图，不是事实。
    //
    // 例外给「成功/失败已定」的那几句：支付失败页上钱确实没出去，
    // 但它是这一屏的结论，让它在金额层被否决，比在这里整页丢掉更好追。
    if (_containsInFlight(text) &&
        !containsAnyWord(text, kInFlightSettledWords)) {
      return null;
    }

    // 【拼团待成团：整页否决】直接付款的拼团会跳去微信付，那一笔由微信的
    // 支付成功页报上来；在这一页再记一次就是同一笔记两遍。先用后付的拼团
    // 要等成团才扣，现在记也早。成团成功页有 kGroupBuyDoneWords 放行。
    // 页面里已经有成交锚点（真的付完了）时不否决，免得把真实支付连带挡掉。
    if (!containsAnyWord(text, kGroupBuyDoneWords) &&
        !settledRefund &&
        containsAnyWord(text, kGroupBuyPendingWords) &&
        !containsAnyWord(text, kSettlementAnchors)) {
      return null;
    }

    // 【先用后付：0 元下单】页面上「实付:¥0」是占位符，钱要等确认收货才扣，
    // 真正的那笔金额印在别处。这类页面要放过「未成交」否决 —— 它本来就还
    // 没付，但货已经在路上，这一笔该记；只在结算页（提交订单/立即支付）
    // 仍然否决，那时连订单都还没生成。
    final bool payLater = containsAnyWord(text, kPayLaterWords);
    final bool pendingScene = containsAnyWord(text, kPendingWords);
    // 【严格模式下「待发货」不算未成交】拼多多付完钱那一页的主标题就是
    // 「待发货」，而完成态动词（实付款 / 支付成功）也在同一屏。按「未成交」
    // 一律否决，会让每一笔真付掉的拼多多订单都不出卡。所以严格模式里只要
    // 页面上写着完成态动词，就不再把它当待付款页看。
    final bool strictSettledVerb =
        strict && containsAnyWord(text, kStrictSettledAnchors);
    // 【成团成功页也放过】「已成团，等待发货」里带「待发货」，那是 kPendingWords
    // 的一员 —— 只按「未成交」否决，一张刚成团、钱已经付掉的拼团单会被整页挡掉。
    final bool groupBuyDone = containsAnyWord(text, kGroupBuyDoneWords);
    if (pendingScene && !settledRefund && !groupBuyDone && !strictSettledVerb) {
      if (!payLater) return null;
      if (containsAnyWord(text, _checkoutWords)) return null;
    }
    // 「余额宝收益 0.03」这种文案里也带金额，但那是利息不是消费。
    //
    // 【为什么还要看位置】电商成交页上「优惠券抵扣 ￥5.00」和文案开头的
    // 「优惠券到账」是两件事：前者是这一笔的一部分，后者整屏都不是消费。
    // 断词落在前八个字里，说明这一屏的主题就是它；落在后面只是附带说明。
    final int noiseAt = _leadingNoiseIndex(text);
    if (noiseAt >= 0 &&
        noiseAt <= 8 &&
        !containsAnyWord(text, _expenseWords) &&
        !settledRefund) {
      return null;
    }

    // 【还款页整类否决】花呗、信用卡的还款选择页上并排三个金额（本期应还、
    // 最低还款、全额），选哪个都是用户还没做的决定。此时弹框等于替他做决定，
    // 而且金额一定是错的 —— 真机上一张「12月账单还款」页就被记成 14.75。
    final bool repayScene = containsAnyWord(text, kRepaySceneWords);
    final bool repaySettled = containsAnyWord(text, kRepaySettledWords);
    if (repayScene && !repaySettled) return null;

    // 【列表页否决用另一张表】用 kUiNoiseWords 计数会把账单详情页也否掉：
    // 那一页同时有「账单详情 支付时间 账单分类 标签 备注」五个界面词，
    // 但它恰恰是一笔真交易。否决交给 kListPageWords（总览/明细/排行/流水），
    // 界面词表只拿去洗备注。
    final int listPage = countAnyWord(text, kListPageWords);
    if (listPage >= 3 && !repaySettled) return null;

    // 【账单详情页只标待核，不否决】钱确实花过，但用户可能只是在翻历史；
    // 直接静默落库会被翻一次记一次，直接否决又会让刚付完来看详情的人漏单。
    final bool billDetail = containsAnyWord(text, kBillDetailWords);

    // 【为什么判方向要用另一份文本】品牌名自带方向词：
    // 「微信支付 收款到账」里的「支付」比「收款」靠前，按最左命中会判成支出，
    // 于是用户收到 200 块被记成一笔 200 块的花销。抹掉品牌名再比就对了。
    //
    // 但分类与账户匹配**必须**用带品牌的那份 —— 「微信钱包」这个账户名
    // 正是从「微信支付」这四个字里认出来的，抹掉就再也对不上账户了。
    final String directionText = text.replaceAll(_brandNoise, ' ');
    final bool hasIncome = containsAnyWord(directionText, _incomeWords);
    final bool hasExpense = containsAnyWord(directionText, _expenseWords);
    // 收支都没写就按支出：支付 App 的弹窗绝大多数是花钱。
    // 两个都有（「支付成功，退款将原路退回」）时按更靠前的那个判 ——
    // 主标题通常在最前面。
    bool isExpense;
    if (hasIncome && hasExpense) {
      isExpense = _firstIndexOf(directionText, _expenseWords) <=
          _firstIndexOf(directionText, _incomeWords);
    } else if (hasIncome) {
      isExpense = false;
    } else {
      isExpense = true;
    }
    // 退款到账是收入，这一点优先于「已退款」里那个「退款」被当支出的可能。
    if (settledRefund) isExpense = false;

    // 【这一笔的边界 —— 误判的总闸】无障碍把整棵文本树拼成一段交给这里，
    // 一段文案里永远有数字：本月支出合计、流水页汇总、余额宝的可用余额、
    // 花呗的待还金额，全都能被金额正则认出来。判据不是「像不像金额」，
    // 而是「这一屏有没有在讲一笔交易」：一个成交/方向锚点都没有，就说明
    // 它是首页、列表或资产页，此时宁可漏一条，也不能凭空记一笔。
    // 【严格成交模式：只认完成态动词】见 PlatformProfile.strictSettlement。
    // 拼多多这类 App 的页面上「立即支付 ¥9.9」「单独购买 ¥8.8」「省 ¥12」
    // 到处都是，弱锚点等于没有锚点。这一档要求整页出现至少一个完成态动词
    // （实付款 / 支付成功 / 已付款 / 拼单成功…），否则整页放弃。
    //
    // 【两个例外，都是「钱的事已经发生」】
    // 1. 退款成功：那是收回一笔钱，与成交同级；
    // 2. 先用后付且货已在路上（已发货 / 待收货 / 确认收货）：钱还没扣，
    //    但这笔开销已经成立 —— 拼多多先用后付的订单页上确实没有完成态动词。
    if (strict) {
      final bool shippedPayLater =
          payLater && containsAnyWord(text, _strictShippedWords);
      if (!strictSettledVerb && !settledRefund && !shippedPayLater) {
        return null;
      }
    }

    final bool hasAnchor = containsAnyWord(text, kTransactionAnchors);
    if (!hasAnchor) return null;

    // 金额取在锚点旁边的那个，而不是「第一个像金额的东西」。
    // 先用后付页有自己的一层：那里的「实付:¥0」是占位符，周围全是优惠额，
    // 通用的锚点顺序在那一页上只会取到减掉的那部分。
    // 【严格模式换一层取金额】完成态动词已经在页面上（上面刚验过），
    // 那就只认贴在这些动词后面的数 —— 同一个页面上「商品总价 ¥11.79」
    // 与「实付款 ¥10.88」并排时，只有后者是这次花的钱。
    final int? cents = payLater
        ? extractPayLaterCents(text, shopping: shopping)
        : strict
            ? strictSettledCents(text, shopping: shopping)
            : extractCents(text, shopping: shopping);
    if (cents == null || cents <= 0) return null;

    final CategoryModel? category = _matchCategory(
      text,
      isIncome: !isExpense,
      platform: platform,
    );
    final AccountModel? account = _matchAccount(text);
    final String note = _noteOf(
      text,
      category: category,
      account: account,
      cents: cents,
    );

    int confidence = 0;
    if (category != null) confidence++;
    if (account != null) confidence++;
    // 【金额证据也算一票】分类与账户都是猜的，只有金额是页面亲口说的。
    // 强锚点直给、或者打分器赢得很干脆（>=5 分）时，这条草稿的可靠度
    // 至少和「分类猜对了」同级 —— 它该能直接入账，不该被挂上待核。
    if (_hasStrongAnchor(text)) confidence++;

    // 【什么时候算「待核」】两件事任一成立就得让用户看一眼：
    // 分类没对上（这一笔会落进「其他支出」，事后极难找），
    // 或者页面里并排着多个候选金额（结论本身不唯一）。
    final List<int> candidates = amountCandidates(text, shopping: shopping);
    // 【待核条件从「有多个候选」改成「打分赢得很勉强」】只要页面有强锚点，
    // 多个候选是正常的（商品价、原价、优惠额都摆着），那不是不确定。
    // 真正不确定的是：没有强锚点、且打分器选中的那个只赢了一两分或并列。
    final _AmountPick? pick = pickBestAmount(text, shopping: shopping);
    final bool weakPick = pick == null || pick.score < 5 || pick.ambiguous;
    // 【页面自己给了几个不同的「实付款」】锚点层取的是最靠前的那个，
    // 可电商页面上「实付款」常出现两三次（商品行、运费行、底部合计）。
    // 出现两种以上数值时不是「猜不出来」，是页面本来就说法不一 —— 这时
    // 一律降级成待核，让用户看一眼，比弹一个错的等他发现强。
    final List<int> anchoredValues = _anchoredValues(text, kSettlementAnchors);
    // 【严格模式下不把「锚点多值」当待核】那张表里混着「支付成功」——
    // 它后面紧跟的往往是商品总价（「支付成功 商品总价 ¥11.79 实付款 ¥10.88」），
    // 于是两种数值并存、每笔都挂待核。严格模式的金额已经由
    // strictSettledCents 按完成态动词顺序定死了，歧义在这里不再成立。
    final bool conflictingAmount = !strict && anchoredValues.length > 1;
    final bool ambiguousAmount = (!strict &&
        (conflictingAmount ||
            (candidates.length > 1 && !_hasStrongAnchor(text) && weakPick)));
    // 【分类缺失不再触发待核】真机上每一笔支付文案里都几乎没有分类线索，
    // 拿它当待核条件等于每笔都挂「待核」，用户会以为功能坏了。
    // 分类空着就让卡片显示「未分类」，落库时由用户点选或事后改；
    // 真正需要人看一眼的只有两种情况：金额不唯一、或者这是账单详情页。
    final CaptureDraftStatus status = (ambiguousAmount || billDetail)
        ? CaptureDraftStatus.needsReview
        : CaptureDraftStatus.ready;
    String? pendingReason;
    if (conflictingAmount) {
      pendingReason = '页面里「实付款」出现了几种金额，确认哪个是这一笔';
    } else if (ambiguousAmount) {
      pendingReason = '页面里有多个金额，认不准哪个是实付';
    } else if (billDetail) {
      pendingReason = '像是账单详情页，确认是刚付的这一笔';
    }

    return CaptureDraft(
      amountCents: cents,
      isExpense: isExpense,
      note: note,
      packageName: candidate.packageName,
      rawText: raw,
      capturedAtMs: candidate.capturedAtMs,
      categoryId: category?.id,
      categoryName: category?.name,
      accountId: account?.id,
      accountName: account?.name,
      confidence: confidence >= 2
          ? CaptureConfidence.high
          : confidence == 1
              ? CaptureConfidence.medium
              : CaptureConfidence.low,
      status: status,
      platformLabel: platform?.label,
      pendingReason: pendingReason,
      orderNo: orderNumberOf(raw),
    );
  }

  /// 抽金额（分）。
  ///
  /// 【三层顺序的意义】
  /// 1. 强成交锚点：锚点词后面紧跟的那个金额。电商页面上「实付款 ¥149.00」
  ///    是对的，「原价 ¥299.00」不是 —— 差别只在前面那几个字。
  /// 2. 弱合计锚点：「合计 ¥149.00」「应付 ¥149.00」。购物车里也有，
  ///    但那时已经被 kPendingWords 挡在前面了。
  /// 3. 全局兜底：符号 → 「元」 → 独立两位小数，按出现顺序取第一个。
  ///
  /// [shopping] 为真时，任何落在干扰标签（原价/券前/分期…）附近的金额
  /// 都不参与第 3 层，因为电商页面的金额密度是三个起。
  static int? extractCents(String raw, {bool shopping = false}) {
    final String text = _sanitize(raw);
    // 【第一层必须是「干净锚点」】「本月支出 13129.50」也含一个锚点词
    // （支出），但它前面挂着「本月」这个限定词 —— 那是页面在报账，
    // 不是在讲这一笔。带限定词的锚点一律不算，见 _qualifiedBefore。
    final int? anchored = _cleanAnchoredCents(text);
    // 【锚点直接给出的值仍然最可信】它是「实付款 ¥149.00」这种明确的
    // 主谓关系，不需要再比。只有锚点落空时，才让打分器去所有候选里挑。
    if (anchored != null) return anchored;

    // 【兜底层从「取第一个」改成「取分最高的」】第一个是排版位置，不是
    // 语义位置。走到这里说明页面没有强锚点，候选之间只能靠证据比。
    final _AmountPick? pick = pickBestAmount(text, shopping: shopping);
    if (pick != null) return pick.cents;

    // 最后一层：什么证据都没有，只取带货币符号的那个 —— 至少它写得像个钱。
    final List<_AmountHit> hits = _collect(
      text,
      shopping: shopping,
      screenNoise: true,
    );
    for (final _AmountHit hit in hits) {
      if (hit.cents > 0 && hit.hasSymbol) return hit.cents;
    }
    return null;
  }

  /// 先用后付在严格模式下唯一放行的那几种「货已在路上」。
  ///
  /// 【为什么只列这几个】先用后付订单页上钱还没扣，但这一笔开销已经成立。
  /// 让它过闸门的条件必须是「订单真的生成了」—— 已发货 / 待收货 / 确认收货
  /// 都在 kPendingWords 里或紧挨着它，所以上面那条否决也被严格模式放过。
  /// 收紧了会漏：用户付完先用后付的单，拼多多只会告诉他「等待发货」。
  static const List<String> _strictShippedWords = <String>[
    '已发货',
    '待收货',
    '确认收货',
    '已收货',
    '等待发货',
  ];

  /// 严格成交模式取金额：只认贴在完成态动词后面的数。
  ///
  /// 【为什么不复用 extractCents】它的第一层 `_cleanAnchoredCents` 用的是
  /// [kSettlementAnchors]，那张表里混着「已收款 / 到账 / 成交价」。拼多多
  /// 页面上「到账」二字会出现在各种提示里，「成交价」四点几分的商品也在写。
  /// 严格模式要的是「实付款 ¥X」这种唯一的主谓关系，所以这里只扫
  /// [kStrictSettledAnchors]，并且要求金额落在动词后面。
  ///
  /// 【找不到就返回 null，不退回打分器】退回等于把严格模式作废：打分器最
  /// 后还有一层「取带符号的第一个」，那正是拼多多商品页上那个 ¥9.9。
  static int? strictSettledCents(String raw, {bool shopping = false}) {
    final String text = _sanitize(raw);
    final List<_AmountHit> hits = _collect(text, shopping: shopping);

    for (final String anchor in kStrictSettledAnchors) {
      int from = text.indexOf(anchor);
      while (from >= 0) {
        final int start = from + anchor.length;
        final int end = start + 24;
        for (final _AmountHit h in hits) {
          if (h.at < start || h.at > end) continue;
          if (h.cents <= 0) continue;
          // 「共优惠 ¥4.32」这种减掉的部分挨着动词也不算。
          if (_isDiscountArea(h.before)) continue;
          return h.cents;
        }
        from = text.indexOf(anchor, from + anchor.length);
      }
    }
    return null;
  }

  /// 先用后付订单页取金额。
  ///
  /// 【这一页的特殊之处】「实付:¥0」是占位符 —— 钱要等确认收货才扣，
  /// 页面上写着「售中，暂时不会确认收货并自动付款」。所以不能像普通页面
  /// 那样「锚点后第一个数」：第一个数是 0，跳过；再往下就是「补贴后共优惠
  /// ¥4.32」这种减掉的部分。真机上 4.5 斤红薯被弹成 ¥2.72、800 克烤鸭被
  /// 弹成 ¥1.31，都是这么来的：2.72 = 4.32 - 1.6（首单立减），1.31 = 2.01 - 0.7。
  ///
  /// 【取值顺序】
  /// 1. 锚点后真有钱（定金已付的场景）—— 直接用，与普通页面一致。
  /// 2. 否则取「不挨着优惠词」的那个数里最大的一个。这类页面剩下的数字
  ///    只可能是商品价与优惠额两组，剥掉后者就唯一了。
  /// 3. 都剥没了就退回去取最大的一个 —— 宁可给个大数让用户改，
  ///    也不要因为规则太严整页不出卡。
  static int? extractPayLaterCents(String raw, {bool shopping = false}) {
    final String text = _sanitize(raw);
    final List<_AmountHit> hits = _collect(text, shopping: shopping);

    // 【第一层：锚点后 24 字内的数】
    // 【别用 substring 截那 24 字】截断点会正好落在金额中间：
    // 「实付:¥0 … ¥10.88」截成「… ¥10」，于是 ¥10.88 变成 ¥10 被返回 ——
    // 真机上红薯那一笔就是这么从 10.88 变成 10.00 的。改成先在一整段上
    // 收集命中，再按位置筛「落在锚点后面 24 字以内」的那些。
    for (final String anchor in kSettlementAnchors) {
      final int at = text.indexOf(anchor);
      if (at < 0) continue;
      final int from = at + anchor.length;
      final int to = from + 24;
      for (final _AmountHit h in hits) {
        if (h.at < from || h.at > to) continue;
        if (h.cents > 0) return h.cents;
      }
    }

    int? clean;
    int? any;
    for (final _AmountHit h in hits) {
      if (h.cents <= 0) continue;
      if (any == null || h.cents > any) any = h.cents;
      if (_isDiscountArea(h.before)) continue;
      if (clean == null || h.cents > clean) clean = h.cents;
    }
    return clean ?? any;
  }

  /// 这个金额前面那段字是不是在讲「减掉了多少」。
  static bool _isDiscountArea(String before) {
    if (containsAnyWord(before, kDiscountNoiseAnchors)) return true;
    // 「共优惠」「已减」之外还有「立省」「约省」这类零散写法，
    // 单字兜一层：优惠相关的几个字挨着金额，基本只剩减掉的数。
    for (final String ch in const <String>['优', '惠', '减', '省', '折']) {
      if (before.contains(ch)) return true;
    }
    return false;
  }

  /// 订单号：同一张单只该记一次，隔多久都一样。
  ///
  /// 【为什么要它】同一笔订单页会被反复上报：商家发货、补贴变动、用户
  /// 切回来瞄一眼，每一帧都是一条候选，金额/方向/包名全一样。90 秒冷却
  /// 挡得住一次滑动，挡不住「今天记过、明天又跳一次」。有单号时按单号判重。
  ///
  /// 形态是 `261204-575222617622787` 这种「日期-流水」或一长串纯数字；
  /// 太短的串不当单号 —— 那是金额、件数、倒计时。
  static final RegExp _orderNo = RegExp(r'[0-9]{6,}-[0-9]{6,}|[0-9]{15,}');

  static String? orderNumberOf(String raw) {
    final RegExpMatch? m = _orderNo.firstMatch(raw);
    return m?.group(0);
  }

  /// 页面里所有像金额的东西（去重、排序后），单位是分。
  static List<int> amountCandidates(String raw, {bool shopping = false}) {
    final String text = _sanitize(raw);
    final List<_AmountHit> hits = _collect(text, shopping: shopping);
    final List<int> out = <int>[];
    for (final _AmountHit hit in hits) {
      if (hit.cents <= 0) continue;
      if (out.contains(hit.cents)) continue;
      out.add(hit.cents);
    }
    return out;
  }

  /// 限定词：锚点前面挂着这些字，金额就不是「这一笔」。
  ///
  /// 【为什么必须在锚点上做减法】「支出」「收入」本身是成交词与方向词，
  /// 但 App 首页把它们用在汇总上：「本月支出 13129.50」。锚点命中、金额
  /// 也在它旁边，看起来一切正常 —— 真机上那张 ¥13129.50 就是这么来的。
  static const List<String> _anchorQualifiers = <String>[
    '本月',
    '上月',
    '本周',
    '上周',
    '本年',
    '去年',
    '今日',
    '昨日',
    '本日',
    '累计',
    '总计',
    '合计',
    '平均',
    '剩余',
    '待还',
    '可用',
    '冻结',
    '本月累计',
  ];

  /// 锚点后面的金额，跳过带限定词的锚点，强锚点优先于弱锚点。
  static int? _cleanAnchoredCents(String text) {
    final int? strong = _anchoredCents(text, kSettlementAnchors);
    if (strong != null) return strong;
    return _anchoredCents(text, kTotalAnchors);
  }

  /// 锚点词后面那个金额。锚点与金额之间最多隔 24 个字（换行算 1 个）。
  ///
  /// 【为什么限 24 字】「实付款」与它的数字之间通常只有冒号或空格；
  /// 放开长度就会把下一行的另一个金额也算成同一句，而那往往是优惠。
  ///
  /// 【为什么会 skip 一个锚点】锚点前 6 个字里出现限定词（本月/累计/可用）
  /// 说明这个锚点是页面在报账，不是这一笔的成交词。跳过它，让后面的
  /// 真锚点（或兜底层）去认，比在这里硬取一个错数字强。
  static int? _anchoredCents(String text, List<String> anchors) {
    int bestAt = 1 << 30;
    int? bestCents;
    for (final String anchor in anchors) {
      int from = 0;
      while (true) {
        final int at = text.indexOf(anchor, from);
        if (at < 0) break;
        from = at + anchor.length;
        if (at >= bestAt) continue;
        final int head = at - 6 < 0 ? 0 : at - 6;
        if (containsAnyWord(text.substring(head, at), _anchorQualifiers)) {
          continue;
        }
        final String tail = text.substring(
          from,
          from + 24 > text.length ? text.length : from + 24,
        );
        final _AmountHit? hit = _firstHitIn(tail, shopping: false);
        if (hit == null) continue;
        bestAt = at;
        bestCents = hit.cents;
      }
    }
    return bestCents;
  }

  static bool _hasStrongAnchor(String text) =>
      containsAnyWord(text, kSettlementAnchors);

  /// 同一组锚点在页面上给出的所有互不相同的金额（只留正数）。
  ///
  /// 【为什么需要它】锚点取值的顺序是「最靠前的锚点赢」，可现实页面里
  /// 「实付款」会出现两三次：商品行一次、运费行一次、底部合计一次。
  /// 取其中任一个都可能错，而错的那一个在界面上看不出任何异常 —— 用户
  /// 只会看到弹出来的数字不对。这一层不加判断，只负责把「页面自己
  /// 说了几种不同的钱」这件事报上去，由 parse 决定降级成待核。
  ///
  /// 花有谱的 uniqueLabeledAmount 走得更远（多值直接返回 null），我们
  /// 不跟：整页不出卡等于漏单，而漏单比多一次确认更贵。
  static List<int> _anchoredValues(String text, List<String> anchors) {
    final List<int> out = <int>[];
    for (final String anchor in anchors) {
      int from = 0;
      while (true) {
        final int at = text.indexOf(anchor, from);
        if (at < 0) break;
        from = at + anchor.length;
        final int head = at - 6 < 0 ? 0 : at - 6;
        if (containsAnyWord(text.substring(head, at), _anchorQualifiers)) {
          continue;
        }
        final String tail = text.substring(
          from,
          from + 24 > text.length ? text.length : from + 24,
        );
        final _AmountHit? hit = _firstHitIn(tail, shopping: false);
        if (hit == null || hit.cents <= 0) continue;
        if (!out.contains(hit.cents)) out.add(hit.cents);
      }
    }
    return out;
  }

  /// 给一个候选金额打分，分高的那个才是这一笔。
  ///
  /// 【为什么不再「取第一个」】「第一个」是位置序，不是可靠度序。电商订单页
  /// 上第一个数字往往是商品编号或规格（550ml、4.5 斤），中间是优惠额，
  /// 最后才是真金额；靠位置取，等于把页面排版当成语义。这里改成按证据打分：
  /// 紧跟在成交锚点后面 +5，带货币符号 +2，落在 svip/优惠/汇总词附近 -6，
  /// 负分即淘汰。同分时取靠后的那个 —— 收据页的实付总在商品明细下面。
  static _AmountPick? pickBestAmount(String raw, {bool shopping = false}) {
    final String text = _sanitize(raw);
    final List<_AmountHit> hits = _collect(text, shopping: false);
    if (hits.isEmpty) return null;

    // 锚点位置：金额落在锚点后 0~24 字内是「实付款 ¥149」这种正序写法，
    // 落在锚点前 0~24 字内是「转账 88.00 已到账」这种倒序写法 —— 中文页面
    // 两种都常见，只认正序会把一整类正常账单判成无金额。
    final List<int> anchorStarts = <int>[];
    final List<int> anchorEnds = <int>[];
    for (final String anchor in <String>[
      ...kSettlementAnchors,
      ...kTotalAnchors,
    ]) {
      int from = 0;
      while (true) {
        final int at = text.indexOf(anchor, from);
        if (at < 0) break;
        from = at + anchor.length;
        final int head = at - 6 < 0 ? 0 : at - 6;
        if (containsAnyWord(text.substring(head, at), _anchorQualifiers)) {
          continue;
        }
        anchorStarts.add(at);
        anchorEnds.add(from);
      }
    }

    int? bestCents;
    int bestScore = -1000;
    int bestAt = -1;
    bool tie = false;
    // 同一个金额会同时被 ¥ 正则和裸数字正则各命中一次（位置差 1）；
    // 那是同一笔钱的两条记录，不能让它既当候选又当"并列"。
    final Set<int> evaluated = <int>{};
    for (final _AmountHit h in hits) {
      if (!evaluated.add(h.cents)) continue;
      if (h.cents <= 0) continue;
      int score = 0;
      if (h.hasSymbol) score += 2;
      // 【距离也进分】原来只要落在锚点后 24 字内就一律 +5，于是「实付款
      // ¥10.88」里紧贴着锚点的那个，和隔了二十来个字的另一个金额同分，
      // 只能靠「同分取靠后」去掷骰子。中文收据页的实付几乎总贴在锚点
      // 右边一两格，隔远了那个多半是明细行 —— 距离要折进证据强度里。
      for (final int end in anchorEnds) {
        final int gap = h.at - end;
        if (gap < 0 || gap > 24) continue;
        score += gap <= 6
            ? 5
            : gap <= 16
                ? 3
                : 1;
        break;
      }
      // 倒序写法给 3 分而不是 5：锚点跟在数字后面时，那个锚点也可能是
      // 下一行的主题词（「88.00\n已到账 200.00」），证据比正序弱一档。
      for (final int start in anchorStarts) {
        final int gap = start - h.at;
        if (gap <= 0 || gap > 24) continue;
        score += gap <= 6 ? 3 : 1;
        break;
      }
      if (containsAnyWord(h.before, kDiscountNoiseAnchors)) score -= 6;
      if (containsAnyWord(h.before, kAmountNoiseAnchors)) score -= 4;
      if (containsAnyWord(h.before, kScreenNoiseAnchors)) score -= 6;
      if (shopping && _isDiscountArea(h.before)) score -= 4;
      if (score > bestScore || (score == bestScore && h.at > bestAt)) {
        tie = score == bestScore && bestCents != null && h.cents != bestCents;
        bestScore = score;
        bestCents = h.cents;
        bestAt = h.at;
      } else if (score == bestScore) {
        tie = true;
      }
    }
    if (bestCents == null || bestScore <= 0) return null;
    return _AmountPick(bestCents, bestScore, tie);
  }

  /// 收集金额命中，连同它前面 16 个字一起带出去（用来查干扰标签）。
  ///
  /// [screenNoise] 为真时剔除屏幕级干扰锚点（余额/可用/收益/本月支出…）
  /// 附近的金额。只有「全局兜底」这一层需要它 —— 从锚点旁边取钱时，
  /// 那个金额本来就是锚点自己管的，再按屏幕词剔除会误伤。
  static List<_AmountHit> _collect(
    String text, {
    required bool shopping,
    bool screenNoise = false,
  }) {
    final List<_AmountHit> hits = <_AmountHit>[];
    void scan(RegExp re, {bool symbol = false}) {
      for (final RegExpMatch m in re.allMatches(text)) {
        final String? g = m.group(1);
        if (g == null) continue;
        final int? cents = centsOfDecimal(g);
        if (cents == null || cents <= 0) continue;
        final int start = m.start;
        // 【前视窗口只取 8 个字】原来取 16 个，会把上一个金额和它前面的
        // 标签一起框进来：「大促后共优惠 ¥2.01 商品总额 ¥11.79」里，
        // 11.79 的 before 变成了「后共优惠 ¥2.01 商品总额」—— 里面带着
        // 「优惠」两个字，于是真金额被当成优惠额直接淘汰，整页取不到钱。
        // 只留紧挨着的 8 个字，标签就得真的贴着数字才算数。
        final int from = start - 8 < 0 ? 0 : start - 8;
        final String before = text.substring(from, start);
        hits.add(_AmountHit(cents, start, before, symbol));
      }
    }

    scan(_symbolAmount, symbol: true);
    scan(_yuanAmount);
    // 负号金额排在 plain 前面：`-38.16` 与 `38.16` 命中同一处时，
    // 位置相同，靠 sort 的稳定性任意取一个；先扫让它有一份记录即可。
    scan(_signedAmount);
    scan(_plainAmount);
    hits.sort((_AmountHit a, _AmountHit b) => a.at.compareTo(b.at));
    return hits.where((_AmountHit h) {
      if (screenNoise && containsAnyWord(h.before, kScreenNoiseAnchors)) {
        return false;
      }
      if (shopping && containsAnyWord(h.before, kAmountNoiseAnchors)) {
        return false;
      }
      return true;
    }).toList(growable: false);
  }

  static _AmountHit? _firstHitIn(String text, {required bool shopping}) {
    final List<_AmountHit> hits = _collect(text, shopping: shopping);
    for (final _AmountHit h in hits) {
      if (h.cents > 0) return h;
    }
    return null;
  }

  /// 小数字符串 → 分。整数运算，不做浮点乘法。
  ///
  /// 接受 `28`、`28.5`、`28.50`；拒绝超过两位小数、非数字、超过 7 位整数。
  static int? centsOfDecimal(String text) {
    final String s = text.trim();
    if (s.isEmpty) return null;
    final int dot = s.indexOf('.');
    final String yuanPart = dot < 0 ? s : s.substring(0, dot);
    String fracPart = dot < 0 ? '' : s.substring(dot + 1);
    if (yuanPart.isEmpty || yuanPart.length > 7) return null;
    // 【四位小数】OCR 与无障碍偶尔把「10.88」念成「10.8800」；尾随的零
    // 抹掉不改金额，抹完还剩三位以上才说明这数认不准，整条丢。
    while (fracPart.length > 2 && fracPart.endsWith('0')) {
      fracPart = fracPart.substring(0, fracPart.length - 1);
    }
    if (fracPart.length > 2) return null;
    final int? yuan = int.tryParse(yuanPart);
    if (yuan == null || yuan < 0) return null;
    int frac = 0;
    if (fracPart.isNotEmpty) {
      final int? parsed = int.tryParse(fracPart);
      if (parsed == null) return null;
      frac = fracPart.length == 1 ? parsed * 10 : parsed;
    }
    return yuan * 100 + frac;
  }

  /// 分类：分类名直配 → 口语同义词 → 连锁品牌 → 平台倾向。
  ///
  /// 【品牌排在平台倾向前面】「蜜雪冰城 ￥6.00」这一屏，品牌是文字证据，
  /// 平台倾向只是「淘宝就归购物」的猜测，证据要比猜测先说话。
  ///
  /// 【平台倾向排在最后】它是按包名猜的，比文案证据弱一档：
  /// 淘宝页面上买药，文案里写着「药品」，那还是医疗；
  /// 只有文案里一个字都没提时，才退回「电商就是购物」。
  CategoryModel? _matchCategory(
    String text, {
    required bool isIncome,
    PlatformProfile? platform,
  }) {
    final String type = isIncome ? 'income' : 'expense';
    for (final CategoryModel c in _categories) {
      if (c.isArchived) continue;
      if (c.name.isEmpty) continue;
      if (c.type.name != type) continue;
      if (text.contains(c.name)) return c;
    }
    final String? key = firstSynonymGroup(text, kCategorySynonyms);
    if (key != null) {
      for (final CategoryModel c in _categories) {
        if (c.isArchived || c.name != key) continue;
        if (c.type.name != type) continue;
        return c;
      }
    }
    // 品牌：商户行里的店名是精确证据（「蜜雪冰城 ￥6.00」就是餐饮）。
    // 这里故意不接 category_cues 那一层泛特征词 —— 支付页文案是系统生成的，
    // 「商品」「订单」「快递」这类词到处都是，接进来会把一堆页面判成购物。
    // 泛词兜底只该用在用户自己打字的聊聊页。
    final String? brandKey = brandCategoryOf(text);
    if (brandKey != null) {
      for (final CategoryModel c in _categories) {
        if (c.isArchived || c.name != brandKey) continue;
        if (c.type.name != type) continue;
        return c;
      }
    }
    final List<String> hints = platform?.categoryHints ?? const <String>[];
    for (final String hint in hints) {
      for (final CategoryModel c in _categories) {
        if (c.isArchived || c.name != hint) continue;
        if (c.type.name != type) continue;
        return c;
      }
    }
    return null;
  }

  AccountModel? _matchAccount(String text) {
    for (final AccountModel a in _accounts) {
      if (!a.isActive || a.name.isEmpty) continue;
      if (text.contains(a.name)) return a;
    }
    for (final MapEntry<String, List<String>> entry
        in kAccountSynonyms.entries) {
      if (!containsAnyWord(text, entry.value)) continue;
      for (final AccountModel a in _accounts) {
        if (a.isActive && a.name.contains(entry.key)) return a;
      }
    }
    return null;
  }

  /// 备注：先找「商户/店铺/商品」标签后面那段字，找不到再抹词兜底。
  ///
  /// 【为什么标签优先】自动记账的备注要能一眼看出「这是什么钱」。
  /// 抹词法在电商页面上会剩下一堆商品标题里的形容词，而标签后面那段
  /// 通常就是商户名，正好是用户事后翻账时唯一有用的信息。
  String _noteOf(
    String text, {
    required CategoryModel? category,
    required AccountModel? account,
    int? cents,
  }) {
    // 【顺序：标签 → 按行 → 抹词】标签是页面明写的「收款方：xxx」，最可信；
    // 按行取商户排第二（真机上报的是原生窗口拼的几行，商户名贴在金额旁边）；
    // 抹词兜底只留给单行文本。
    final String? labelled = _labelledValue(text);
    if (labelled != null) {
      // 【标签值也要清一遍】「收款方：楼下小饭馆 吃饭」取到的是半句话，
      // 尾巴上挂着分类口语词。这里只抹方向词与成交词，不抹分类同义词 ——
      // 「永辉超市」里的「超市」抹掉就只剩「永辉」，那才是把商户名弄坏。
      String value = labelled;
      // 界面自述词也要抹：「收款方：顺丰速运 完成」里的「完成」是按钮，
      // 不是商户名的一部分。这张表按整词抹，商户名里不会有「完成」两字。
      for (final String w in <String>[
        ..._expenseWords,
        ..._incomeWords,
        ...kUiNoiseWords,
        '支付成功',
        '交易成功',
        '成功',
      ]) {
        value = value.replaceAll(w, ' ');
      }
      // 【分类口语词只按整词抹，不按子串】「楼下小饭馆 吃饭」尾巴上那个
      // 「吃饭」是分类信号，该去掉；但词表里还有「饭馆」这种短词，用
      // replaceAll 会把「小饭馆」里的「饭馆」也啃掉，最后剩下的商户名
      // 是「小」—— 那不是把商户名弄坏，是把整条备注弄没了。
      // 支付文案里的口语词几乎总是空格隔开的，所以按 token 整词比对。
      final Set<String> synonymWords = <String>{
        for (final List<String> words in kCategorySynonyms.values) ...words,
      };
      value = value
          .split(' ')
          .where((String token) =>
              token.isNotEmpty && !synonymWords.contains(token))
          .join(' ');
      value = value.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (value.isNotEmpty) return _clip(value);
    }

    // 【按行取商户名】没有标签的成交页（微信/支付宝/美团弹层）靠这一步：
    // 商户名就在金额上下三行内。整段抹词法在这种多行文本上会拼出
    // 「静水 捐 建乡村小学图书角」这种半句话，按行取只拿那一行。
    final String? merchant = _merchantNearAmount(text, cents);
    if (merchant != null) return merchant;

    // 【多行文本到此为止】原生侧只上报「成交锚点 ±5 行」，多行却既没商户行
    // 也没有商户标签时，说明这一屏的商户名压根不在窗口里。此时抹词兜底
    // 只会拼出「支付方式 银行卡 完成」这种半句话，不如留空让用户自己填。
    if (text.contains('\n')) return '';

    String s = text;
    if (category != null) s = s.replaceAll(category.name, ' ');
    if (account != null) s = s.replaceAll(account.name, ' ');
    // 【为什么不再抹分类口语词】「永辉超市」里的「超市」、「淘宝小店」里的
    // 「淘宝」都是商户名的一部分，抹掉之后剩下的字更像乱码。分类名本身
    // 已经在上面抹过，把同义词留着比抹残更可读。
    for (final List<String> words in kAccountSynonyms.values) {
      for (final String w in words) {
        s = s.replaceAll(w, ' ');
      }
    }
    // 【必须长的先抹】「实付款」里含「付款」：先抹短的会把长词拆成两段，
    // 剩下一个孤零零的「实」。按长度降序替换，长词才不会被子串抢先。
    final List<String> strip = <String>[
      ..._expenseWords,
      ..._incomeWords,
      ..._noiseWords,
      ...kUiNoiseWords,
      ...kSettlementAnchors,
      ...kAmountNoiseAnchors,
      '支付成功',
      '交易成功',
      '成功',
      '通知',
      '详情',
      '查看',
      '订单',
      '已关闭',
    ]..sort((String a, String b) => b.length.compareTo(a.length));
    for (final String w in strip) {
      s = s.replaceAll(w, ' ');
    }
    s = s.replaceAll(_symbolAmount, ' ').replaceAll(_yuanAmount, ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return _clip(s);
  }

  /// 金额附近那一行的商户名。
  ///
  /// 【为什么要有这一步】原生侧现在只上报「成交锚点上下各五行」，商户名
  /// 就贴在金额旁边（「支付成功 / 静水（**华） / ￥5.50」）。整段抹词法在
  /// 这种多行文本上会拼出「静水 捐 建乡村小学图书角」这种半句话，
  /// 而按行取只拿那一行。
  static String? _merchantNearAmount(String text, int? cents) {
    final List<String> lines = text
        .split(RegExp(r'[\n|]'))
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty)
        .toList(growable: false);
    if (lines.length < 2) return null;

    // 金额行的位置：优先认「分值等于取到的那笔」的行，否则第一个像金额的行。
    int moneyLine = -1;
    for (int i = 0; i < lines.length; i++) {
      final int? hit = extractCents(lines[i]);
      if (hit == null) continue;
      if (cents != null && hit == cents) {
        moneyLine = i;
        break;
      }
      if (moneyLine < 0) moneyLine = i;
    }
    if (moneyLine < 0) return null;

    // 先往前再往后：微信/支付宝的弹层是「标题 / 商户 / 金额」，
    // 美团是「平台 / 支付成功 / 金额」，商户都在金额上方。
    for (int step = 1; step <= _merchantSearchRadius; step++) {
      final int back = moneyLine - step;
      if (back >= 0 && _isMerchantLine(lines[back])) {
        return _clip(lines[back]);
      }
      final int ahead = moneyLine + step;
      if (ahead < lines.length && _isMerchantLine(lines[ahead])) {
        return _clip(lines[ahead]);
      }
    }

    // 【最后看页面顶部】电商订单详情页的版式是「订单详情 / 店铺名 / 商品名 …
    // 金额」，店铺名离金额常常隔着五六行，超出上面的搜索半径。红薯那一单的
    // 「村婆婆官方旗舰店」就在这一位置：不远，但也不在半径内。只扫顶部三行，
    // 再往下就是商品标题与优惠说明，那些不是商户。
    final int topLimit = lines.length < 3 ? lines.length : 3;
    for (int i = 0; i < topLimit; i++) {
      if (_isMerchantLine(lines[i])) return _clip(lines[i]);
    }
    return null;
  }

  /// 金额附近最多看几行。原生侧窗口是 ±5 行，这里收窄到 3：
  /// 再远就是广告位和按钮了。
  static const int _merchantSearchRadius = 3;

  /// 商品规格片段：「550ml」「4.5斤」「2.0L」「65W」「5000mAh」。
  ///
  /// 【为什么单列一张】判断「这行有没有卡号/长连号」的正则会把商品名里的
  /// 「550ml」误判成脏数据；把规格先摘掉，剩下还有三位连号才是真脏。
  static final RegExp _specUnit = RegExp(
    r'[0-9]+(?:\.[0-9]+)?\s*(?:ml|mL|ML|L|l|g|G|kg|KG|克|千克|毫升|升|斤|两|只|个|袋|包|片|支|瓶|盒|件|套|寸|cm|mm|mAh|W|V|w|v|m|x|X|\*)',
    caseSensitive: false,
  );

  /// 订单状态行。这些行在订单页上紧挨着金额，但不是商户名。
  static const List<String> _orderStatusWords = <String>[
    '发货',
    '收货',
    '签收',
    '送达',
    '运输中',
    '配送',
    '催单',
    '待付款',
    '已付款',
    '确认收货',
  ];

  /// 这一行像不像商户名。
  ///
  /// 【判据全是「不像」】商户名没有任何格式可依，只能一层层排除：
  /// 带金额的（那是钱）、带界面词的（「付款方式」「完成」）、
  /// 带成交词的（「支付成功」）、带账户词的（「招商银行储蓄卡」）、
  /// 带三位以上连号的（卡号尾号 / 点赞数 / 交易单号）。
  static bool _isMerchantLine(String line) {
    if (line.length < 2 || line.length > 24) return false;
    if (extractCents(line) != null) return false;
    // 【商品规格不是卡号】「可口可乐550ml*24」里有三位连号，被上一条当成
    // 卡号 / 点赞数那种脏行挡掉了，于是备注落到「已成团，等待发货」上。
    // 先把「数字+单位」这类规格片段抹掉再看连号，规格就没问题了。
    if (RegExp(r'[0-9]{3,}').hasMatch(line.replaceAll(_specUnit, ''))) {
      return false;
    }
    if (containsAnyWord(line, kUiNoiseWords)) return false;
    if (containsAnyWord(line, kListPageWords)) return false;
    if (containsAnyWord(line, kSettlementAnchors)) return false;
    if (containsAnyWord(line, kTotalAnchors)) return false;
    if (containsAnyWord(line, _expenseWords)) return false;
    if (containsAnyWord(line, _incomeWords)) return false;
    if (containsAnyWord(line, _noiseWords)) return false;
    // 【单号不是商户名】抹掉长连号之后「订单号 261204-…」会剩下一行干干净净
    // 的「订单号」，长度合法、不含金额，于是被当成店铺名写进备注。
    if (containsAnyWord(line, const <String>['订单号', '订单编号', '单号'])) {
      return false;
    }
    // 【页面标题不是商户名】顶部兜底会扫到「订单详情」「商品信息」这类标题，
    // 它们既不带金额也不带界面词，光靠前面几张表拦不住。
    if (containsAnyWord(line, const <String>[
      '详情',
      '信息',
      '状态',
      '售后',
      '客服',
      '评价',
      '物流',
    ])) {
      return false;
    }
    // 【订单状态不是商户名】「已成团，等待发货」「待收货」「运输中」这类行
    // 长度合法、没有金额、也没有上面那些界面词，很容易被当成店铺名。
    if (containsAnyWord(line, _orderStatusWords)) return false;
    if (containsAnyWord(line, kGroupBuyDoneWords)) return false;
    if (containsAnyWord(line, kGroupBuyPendingWords)) return false;
    for (final List<String> words in kAccountSynonyms.values) {
      if (containsAnyWord(line, words)) return false;
    }
    // 【平台名不是商户名】抖音的成交页第一行就是「抖音」，它既不是界面词
    // 也不是成交词，光靠前面几张表挡不住 —— 得显式按平台画像排除。
    for (final PlatformProfile profile in kPlatformProfiles.values) {
      if (line.contains(profile.label)) return false;
    }
    // 纯符号/数字行不是商户名。
    return RegExp(r'[\u4e00-\u9fa5A-Za-z]').hasMatch(line);
  }

  /// 标签后面那段值。「商户全称：楼下便利店」→「楼下便利店」。
  static String? _labelledValue(String text) {
    for (final String label in kMerchantLabels) {
      final int at = text.indexOf(label);
      if (at < 0) continue;
      int from = at + label.length;
      // 【标签后面必须紧跟分隔符】「付款方式 网商银行储蓄卡」里的「付款方」
      // 也是这张表的一员，不卡这一下就会把「式 网商银行储蓄卡」当商户名。
      // 真实念法是「收款方 张三」「商户全称：星巴克」，标签后必是空格或冒号。
      if (from >= text.length || !_isSeparator(text[from])) continue;
      while (from < text.length && _isSeparator(text[from])) {
        from++;
      }
      if (from >= text.length) continue;
      int to = from;
      while (to < text.length && !_isLineEnd(text[to])) {
        to++;
      }
      final String raw = text.substring(from, to).trim();
      final String value = raw.split(RegExp(r'\s{2,}')).first.trim();
      if (value.isEmpty) continue;
      // 值本身是纯数字或金额时不算商户名。
      if (RegExp(r'^[0-9.,¥￥$元\s]+$').hasMatch(value)) continue;
      return value;
    }
    return null;
  }

  static bool _isSeparator(String ch) =>
      ch == ':' ||
      ch == '：' ||
      ch == ' ' ||
      ch == '\u3000' ||
      ch == '|' ||
      ch == '-' ||
      ch == '—' ||
      ch == '，' ||
      ch == ',';

  static bool _isLineEnd(String ch) => ch == '\n' || ch == '|';

  static String _clip(String s) {
    String out = s;
    out = out.replaceAll(RegExp(r'^[\s，,。.、:：;；\-—]+'), '');
    out = out.replaceAll(RegExp(r'[\s，,。.、:：;；\-—]+$'), '');
    if (out.length > 24) out = out.substring(0, 24).trim();
    return out;
  }

  static int _firstIndexOf(String text, List<String> words) {
    int best = -1;
    for (final String w in words) {
      final int at = text.indexOf(w);
      if (at >= 0 && (best < 0 || at < best)) best = at;
    }
    return best < 0 ? 1 << 30 : best;
  }
}

/// 一次金额命中：分 + 在原文里的位置 + 前面 16 个字。
@immutable
class _AmountHit {
  const _AmountHit(this.cents, this.at, this.before, [this.hasSymbol = false]);

  final int cents;
  final int at;
  final String before;

  /// 这个数字前面是不是带着 ¥ / ￥ / $。
  ///
  /// 【为什么这算一分证据】支付回执页里带符号的那个才是钱：「商品价 10.88」
  /// 与「¥10.88」说的是同一件事，但「共优惠 4.32」常常不带符号。
  /// 符号本身不是判据，只是打分时的一票。
  final bool hasSymbol;
}

/// 一次金额选取的结果：选中了多少、它得了多少分、是不是有两个同分候选。
///
/// 【为什么要带分数出来】老实现只返回一个 int，调用方无法区分「锚点直给的
/// 确定值」与「兜底捡到的最后一个数」。这两种情况的可靠度差一个量级：
/// 前者可以直接入账，后者必须让用户看一眼。
class _AmountPick {
  const _AmountPick(this.cents, this.score, this.ambiguous);

  final int cents;
  final int score;
  final bool ambiguous;
}

import 'package:flutter/foundation.dart';

/// 平台画像：来源包名 → 展示名 + 分类倾向。
///
/// 【为什么按包名而不是按文案里的品牌名】电商页面上「淘宝」「京东」这类字样
/// 到处都是（推荐位、店铺名、客服话术），文案里命中一个不足为凭。包名是
/// 系统给的，改不了也伪造不了 —— 它才是「这一屏到底来自哪个 App」的证据。
@immutable
class PlatformProfile {
  const PlatformProfile(
    this.label, {
    this.categoryHints = const <String>[],
    this.isShopping = false,
    this.strictSettlement = false,
  });

  /// 展示用平台名，写进备注与卡片标签。
  final String label;

  /// 是不是「买东西」的地方。为真时金额抽取会启用干扰标签过滤。
  ///
  /// 【为什么不复用 isShoppingPackage】那张表按包名子串猜，'mall' 'shop'
  /// 会误伤到一些读屏页面；这里的表是逐个核对过的精确包名。
  final bool isShopping;

  /// 分类倾向：按顺序在用户已有的分类里找同名项。
  ///
  /// 【为什么不直接写死 categoryId】分类是用户自己的账本结构，
  /// 有人删了「购物」、有人改名叫「网购」。这里只给名字候选，
  /// 由解析器去库里对号 —— 对不上就留空，由界面让用户点。
  final List<String> categoryHints;

  /// 只认「完成态」锚点：整页必须出现实付款/支付成功/已付款这类词，
  /// 且金额必须贴在这个锚点后面，才当作一笔交易。
  ///
  /// 【为什么需要这一档】拼多多这类 App 的页面上金额密度极高：商品详情写
  /// 「¥9.9 单独购买 / ¥8.8 发起拼单」，拼单列表写「已拼 3 件 · 省 ¥12」，
  /// 砍价页满屏都是价签。这些页面里「支付」「消费」「支出」这类弱锚点
  /// 也会出现，只靠弱锚点门禁拦不住，而它们全都不是成交。
  /// 严一档的代价是漏：拼多多里真付完却没弹卡时，用户得手动补记。
  /// 两害相权，宁漏不错 —— 错记的账用户要自己找出来改。
  final bool strictSettlement;
}

/// 已知平台的画像表。key 是包名的前缀。
const Map<String, PlatformProfile> kPlatformProfiles =
    <String, PlatformProfile>{
  'com.taobao.taobao': PlatformProfile(
    '淘宝',
    categoryHints: <String>['购物', '日用', '数码', '其他支出'],
  ),
  'com.tmall.wireless': PlatformProfile(
    '天猫',
    categoryHints: <String>['购物', '日用', '数码', '其他支出'],
  ),
  'com.jingdong.app.mall': PlatformProfile(
    '京东',
    categoryHints: <String>['购物', '数码', '日用', '其他支出'],
  ),
  'com.xunmeng.pinduoduo': PlatformProfile(
    '拼多多',
    categoryHints: <String>['购物', '日用', '其他支出'],
    strictSettlement: true,
  ),
  'com.ss.android.ugc.aweme': PlatformProfile(
    '抖音',
    categoryHints: <String>['购物', '娱乐', '其他支出'],
  ),
  'com.taobao.idlefish': PlatformProfile(
    '闲鱼',
    categoryHints: <String>['购物', '其他支出'],
  ),
  'com.eg.android.AlipayGphone': PlatformProfile(
    '支付宝',
    categoryHints: <String>[],
  ),
  'com.tencent.mm': PlatformProfile(
    '微信',
    categoryHints: <String>[],
  ),
  'com.unionpay': PlatformProfile(
    '云闪付',
    categoryHints: <String>[],
  ),
  'com.icbc': PlatformProfile(
    '工商银行',
    categoryHints: <String>[],
  ),
  'cmb.pb': PlatformProfile(
    '招商银行',
    categoryHints: <String>[],
  ),
  'com.chinamworld.main': PlatformProfile(
    '建设银行',
    categoryHints: <String>[],
  ),
  'com.android.chrome': PlatformProfile(
    '网页',
    categoryHints: <String>[],
  ),
};

/// 电商包名里出现这些片段就按「电商购物」处理。
///
/// 覆盖画像表之外的长尾 App（各种小程序容器、海淘、垂直商城）。
const List<String> kShoppingPackageHints = <String>[
  'taobao',
  'tmall',
  'jingdong',
  'jd.',
  'pinduoduo',
  'pdd',
  'mall',
  'shop',
  'store',
  'xiaohongshu',
  'douyin',
  'kuaishou',
  'suning',
  'vip',
];

/// 完成态锚点：只有这几个词才算「钱已经出去了」。
///
/// 【为什么要另立一张表】[kSettlementAnchors] 与 [kTransactionAnchors] 里
/// 混着「付款」「支付」「消费」这类动作词 —— 它们在任何收银台、任何商品页
/// 的按钮上都会出现，是弱证据。微信/支付宝的成交页只有一句主标题，所以
/// 弱证据也够用；而拼多多的页面上到处是「立即支付」「单独购买 ¥9.9」，
/// 弱证据等于没有证据。严格模式只认这一张表。
const List<String> kStrictSettledAnchors = <String>[
  '实付款',
  '实付',
  '合计实付',
  '订单实付',
  '支付成功',
  '付款成功',
  '交易成功',
  '已付款',
  '已支付',
  '已扣款',
  '扣款成功',
  '支付完成',
  '付款完成',
  '已拼单成功',
  '拼单成功',
  '拼团成功',
  '已成团',
];

/// 关键词锚点：这些词后面跟着的金额才是「这次真花了多少」。
///
/// 【为什么必须分强锚点与弱锚点】电商详情页通常同时出现三个数字：
/// 划线原价、优惠前合计、实付。只有一个是对的 —— 实付。
/// 强锚点是完成态（已/成功/实付），弱锚点是过程态（合计/总额），
/// 过程态在购物车页也出现，权重必须低一档。
const List<String> kSettlementAnchors = <String>[
  '实付款',
  '实付',
  '合计实付',
  '订单实付',
  '支付成功',
  '付款成功',
  '交易成功',
  '已付款',
  '已支付',
  '已扣款',
  '扣款成功',
  '已收款',
  '收款成功',
  '转账成功',
  '到账',
  '已到账',
  '成交价',
  '付款金额',
  '支付金额',
];

/// 弱锚点：结算页的合计行。购物车里也有，权重低于强锚点。
const List<String> kTotalAnchors = <String>[
  '合计',
  '总计',
  '应付',
  '订单金额',
  '支付合计',
  '小计',
  '本次支付',
];

/// 干扰金额：这些词附近的金额不是本次实付。
///
/// 【为什么原价要单独一条】「原价 ¥299 券后 ¥149」两个金额都在，
/// 而原价那个还带货币符号、还排在前面 —— 不做加权就会被它抢走。
const List<String> kAmountNoiseAnchors = <String>[
  '原价',
  '市场价',
  '划线价',
  '券前',
  '优惠前',
  '参考价',
  '预估价',
  '预计',
  '可省',
  '已省',
  '省',
  '优惠券',
  '满减',
  '凑单',
  '立减',
  '抵扣',
  '红包抵',
  '分期',
  '每期',
  '月供',
  '首期',
  '尾款',
  '定金',
  '运费券',
  '积分抵',
  '余额',
  '可用',
  '额度',
  '收益',
  '利息',
  '手续费优惠',
];

/// 未成交状态：页面停在这些字样上，说明这一笔还没付出去。
///
/// 【为什么这条能救一整类误判】购物车、详情页、订单确认页都有
/// 「立即支付」「去结算」这类按钮，金额就印在按钮边上。
/// 没有这条，用户每逛一次商品就可能被记一笔。
const List<String> kPendingWords = <String>[
  '待付款',
  '待支付',
  '待发货',
  '立即支付',
  '立即购买',
  '去结算',
  '去支付',
  '确认支付',
  '确认付款',
  '提交订单',
  '加入购物车',
  '继续购物',
  '再逛逛',
  '倒计时',
  '支付超时',
  '未付款',
];

/// 退款 / 售后页面的干扰词：金额是真的，但这笔钱不是「新花出去的」。
///
/// 与 [kRefundSettledWords] 的区别：这里全是过程态，命中即丢。
const List<String> kRefundNoiseWords = <String>[
  '申请退款',
  '退款中',
  '退款详情',
  '退款售后',
  '售后详情',
  '退货退款',
  '取消订单',
  '已取消',
  '交易关闭',
  '订单关闭',
  '申请售后',
];

/// 退款到账：钱回到账户里，应当记一笔收入（而不是丢弃）。
const List<String> kRefundSettledWords = <String>[
  '退款成功',
  '已退款',
  '退款到账',
  '原路退回',
  '原路返还',
  '退款完成',
];

/// 商户线索：这些标签后面跟的就是「跟谁做的这笔生意」。
/// 【顺序即优先级：长的在前】'商品名称' 必须排在 '商品' 前面，
/// 否则「商品说明」会被 '商品' 先截走，环值里剩下「说明 蜜雪冰城…」。
const List<String> kMerchantLabels = <String>[
  '商户全称',
  '商户名称',
  '商品名称',
  '商品说明',
  '服务项目',
  '收款方',
  '付款方',
  '商户',
  '店铺',
  '卖家',
  '商家',
  '商品',
  '服务',
];

/// 按包名找平台画像。前缀匹配，最长前缀优先。
PlatformProfile? platformOf(String packageName) {
  if (packageName.isEmpty) return null;
  PlatformProfile? best;
  int bestLen = 0;
  for (final MapEntry<String, PlatformProfile> e in kPlatformProfiles.entries) {
    if (!packageName.startsWith(e.key)) continue;
    if (e.key.length > bestLen) {
      best = e.value;
      bestLen = e.key.length;
    }
  }
  return best;
}

/// 这个包名看起来是不是电商 / 商城类。
bool isShoppingPackage(String packageName) {
  if (packageName.isEmpty) return false;
  final String lower = packageName.toLowerCase();
  for (final String hint in kShoppingPackageHints) {
    if (lower.contains(hint)) return true;
  }
  return false;
}

/// 还款 / 账单页：页面上的钱是「待还」，不是「已花」。
///
/// 【为什么整类否决而不是挑金额】花呗、信用卡的还款选择页有一个滑块
/// 和三个金额：本期应还、最低还款、全额还款。选哪个都是用户还没做的
/// 决定，此时弹框等于替他做了决定。
const List<String> kRepaySceneWords = <String>[
  '最低还款',
  '全额还款',
  '分期还款',
  '确认还款',
  '立即还款',
  '去还款',
  '本期应还',
  '剩余应还',
  '待还',
  '账单分期',
  '提前还款',
  '自动还款',
  '还款金额',
  '还款日',
];

/// 还款成功：钱真出去了，仍要出草稿。它是上面那张表的例外。
const List<String> kRepaySettledWords = <String>[
  '还款成功',
  '已还款',
  '还款完成',
];

/// 界面自述词：App 自己的按钮、标签、广告位上的字。
///
/// 【用途只有一件：备注清洗】真实成交页上这些字紧贴着商户名出现
/// （微信的「完成」、美团的「立即领取」、支付宝账单的「商品说明」），
/// 不抹掉就会拼出「静水（**华）· 完成」这种备注。
///
/// 【为什么不再用它做否决】前面一版拿它计数否决页面，结果把账单详情页
/// 也一起否掉了 —— 而账单详情恰恰是一笔真交易。否决交给锚点门禁，
/// 这张表只负责把界面话从备注里剔干净。
const List<String> kUiNoiseWords = <String>[
  '个人中心',
  '松开刷新',
  '下拉刷新',
  '立即添加',
  '打开皮肤中心',
  '打开更多菜单',
  '本月支出',
  '本月收入',
  '本月结余',
  '最近交易',
  '最近记账',
  '资产结余',
  '总资产',
  '完成',
  '回首页',
  '返回商家',
  '返回',
  '关闭',
  '全部',
  '更多',
  '立即领取',
  '去查看',
  '立即领',
  '免费领',
  '去领取',
  '去逛逛',
  '去看看',
  '去使用',
  '点击写备注',
  '请选择',
  '为您推荐',
  '计入收支',
  '联系商家',
  '会员权益记录',
  '支付有礼',
  '支付有福利',
  '支付奖励',
  '今日下单奖励',
  '限时奖励',
  '扣款时间',
  '支付时间',
  '交易时间',
  '付款时间',
  '交易剩余时间',
  '账单详情',
  '账单分类',
  '支付方式',
  '付款方式',
  '交易方式',
  '账单管理',
  '服务详情',
  '商品说明',
  '标签',
  '备注',
];

/// 列表 / 首页特征词：同时出现三个以上，说明读的是总览或流水列表。
///
/// 【为什么与 kUiNoiseWords 分开】「账单详情」也带字，但它是一笔交易；
/// 「总览 明细 排行 流水」才是列表页的骨架。用同一张表计数会把两者
/// 混为一谈 —— 前面一版就是这么把账单页否掉的。
const List<String> kListPageWords = <String>[
  '总览',
  '明细',
  '排行',
  '流水',
  '本月支出',
  '本月收入',
  '本月结余',
  '总资产',
  '资产结余',
  '最近交易',
  '最近记账',
  '个人中心',
  '立即添加',
  '本月预算',
];

/// 账单详情页：钱是真的花过，但用户可能只是在翻历史。
///
/// 【为什么要单独一张表做标记】它不该被否决（可能刚付完就从这里看），
/// 也不该直接静默落库（同一笔会被翻一次记一次）。标成待核，
/// 让他看一眼再决定。
const List<String> kBillDetailWords = <String>[
  '账单详情',
  '交易剩余时间',
  '支付时间',
  '扣款时间',
  '交易单号',
  '商户单号',
];

/// 屏幕级干扰锚点：这些词附近的金额是「页面在报账」，不是「这一笔」。
///
/// 【为什么与 kAmountNoiseAnchors 分两张表】那张表只在电商包名下常开，
/// 因为「原价」「满减」在别的场景里也可能是正常文案；这张表描述的是
/// 「余额/汇总/收益」这类账户自述，任何 App 的首页都长这样，必须常开。
/// 真机上的四条误判里有三条是它拦下的：本月支出合计、流水页汇总数、
/// 余额宝的「可用」余额。
const List<String> kScreenNoiseAnchors = <String>[
  '本月支出',
  '本月收入',
  '本月结余',
  '本月预算',
  '总览',
  '明细',
  '排行',
  '流水',
  '总金额',
  '总资产',
  '资产结余',
  '可用',
  '可用余额',
  '攒着',
  '昨日收益',
  '累计收益',
  '余额宝收益',
  '余额',
  '额度',
  '收益',
  '利息',
  '待还',
  '待收款',
];

/// 方向 / 成交锚点：金额必须与其中某个词挨在一起才算「一笔」。
///
/// 【为什么这条是误判的总闸】整屏拼起来的文本里总有数字，没有锚点就
/// 意味着这屏压根没在讲一笔交易。宁可漏一条，不能在首页上凭空记一笔。
/// 既覆盖完成态（成功/已付/到账），也覆盖动作本身（付款/支付/扫码付）——
/// 后者在扫码付结果页上只出现一次，没有「成功」二字。
const List<String> kTransactionAnchors = <String>[
  '实付款',
  '实付',
  '合计实付',
  '订单实付',
  '支付成功',
  '付款成功',
  '交易成功',
  '已付款',
  '已支付',
  '已扣款',
  '扣款成功',
  '已收款',
  '收款成功',
  '转账成功',
  '到账',
  '已到账',
  '成交价',
  '付款金额',
  '支付金额',
  '还款成功',
  '已还款',
  '退款成功',
  '已退款',
  '付款',
  '支付',
  '收款',
  '转账',
  '扫码付',
  '消费',
  '扣款',
  '支出',
  '收入',
  '买单',
];

/// 先用后付（0 元下单）。
///
/// 【为什么单独一张表】这类订单页面上「实付:¥0」是占位符，钱要等确认收货
/// 才扣。真正的那笔金额印在页面上别处（商品价那一段），而「补贴后共优惠
/// ¥4.32」这种优惠额就紧挨着它。按普通锚点取，先取到 0、跳过，再滑到优惠额
/// 上去 —— 真机上因此弹出过 ¥2.72 和 ¥1.31 两张错卡。
const List<String> kPayLaterWords = <String>[
  '先用后付',
  '先享后付',
  '0元下单',
  '0 元下单',
];

/// 优惠额标签：先用后付订单页上唯一需要躲开的数字都住在这几个词后面。
///
/// 【为什么不用 kAmountNoiseAnchors 顶】那张表里的「省」「优惠券」是给
/// 购物车用的，粒度太粗；而「券后价」在电商详情页恰恰才是实付。
/// 这里只列「明显是减掉的那部分」的说法。
const List<String> kDiscountNoiseAnchors = <String>[
  '共优惠',
  '已优惠',
  '补贴后',
  '大促后',
  '活动后',
  '已减',
  '减免',
  '省下',
  '共省',
];

/// 拼团待成团：钱还没出去，这一屏不该记。
///
/// 【为什么整页否决】直接付款的拼团会跳去微信付，那一笔由微信的支付成功
/// 页报上来；在这一页记等于同一笔记两次。先用后付的拼团要等成团才扣，
/// 现在记也早。两种都不该在「拼团中」这一屏出草稿。
const List<String> kGroupBuyPendingWords = <String>[
  '拼团中',
  '待成团',
  '拼单中',
  '再邀',
  '人拼单',
  '去拼单',
  '参与拼团',
];

/// 拼团已经有结论：成团/成功之后就是一笔真交易，不能被待成团那张表连坐。
const List<String> kGroupBuyDoneWords = <String>[
  '拼团成功',
  '已成团',
  '拼单成功',
  '拼团已完成',
];

/// 「只记支付」模式下的两个源头包名。
///
/// 【为什么要白名单而不是黑名单】黑名单要穷举所有会弹金额的 App，
/// 而这条规则的真实诉求是「我只想让它记我真花钱买东西/吃饭的那一下」。
/// 微信与支付宝的付款结果页一屏一句主标题，判据稳定；其他 App 的页面
/// 从商品详情到账单列表全都带金额，逐个排除等于永远补不完。
const List<String> kPayOnlyPackages = <String>[
  'com.tencent.mm',
  'com.eg.android.AlipayGphone',
];

/// 这个包名是不是白名单里的支付源头。
///
/// 用前缀匹配：微信的进程名在不同 ROM 上带过后缀（com.tencent.mm:push）。
bool isPayOnlyPackage(String packageName) {
  if (packageName.isEmpty) return false;
  for (final String p in kPayOnlyPackages) {
    if (packageName == p || packageName.startsWith(p + ':')) return true;
  }
  return false;
}

/// 自己 App 内部造出来的候选（设置页的「模拟捕获」）。
///
/// 【为什么它们要开例外】白名单是拦真实第三方界面的。模拟测试的包名是
/// 本应用编出来的，本来就不该被自己的规则挡在外面 —— 否则用户拨开开关
/// 之后连「试试能不能认出来」都点不动。
bool isSimulatedPackage(String packageName) =>
    packageName.contains('.simulate') ||
    packageName.startsWith('com.jisuzhang.ledger');

/// 转账 / 红包 / 收款码这类「钱动了但不是消费」的场景词。
///
/// 【为什么不跟 kRefundNoiseWords 合并】那张表的意思是「这笔没成」，
/// 退款失败要放行；这一张的意思是「这笔成了，但它不是一笔消费」，
/// 转账成功、红包到账都该整页丢掉，判据完全不同。
///
/// 【为什么不收「收款」「转入」这两个单字词】微信支付的成功页上就印着
/// 「收款方：楼下便利店」，收进来会把每一笔正常支付都判成转账。
/// 只收指向明确的短语，宁可漏掉「张三向你转账」这类没动词开头的句子。
const List<String> kTransferSceneWords = <String>[
  '转账',
  '转给',
  '转到了',
  '转账到',
  '发起转账',
  '确认转账',
  '接受转账',
  '退还转账',
  '红包',
  '发红包',
  '收红包',
  '领红包',
  '抢红包',
  '拼手气红包',
  '收款码',
  '收钱码',
  '付款码',
  '群收款',
  'AA收款',
  '零钱提现',
  '提现到',
  '提现成功',
  '亲属卡',
  '亲密付',
];

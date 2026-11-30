import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/assistant_defaults_provider.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/auto_capture/domain/capture_lexicon.dart';
import 'package:ledger/features/auto_capture/domain/models/capture_candidate.dart';
import 'package:ledger/features/auto_capture/domain/services/auto_capture_engine.dart';
import 'package:ledger/features/auto_capture/domain/services/capture_deduplicator.dart';
import 'package:ledger/features/auto_capture/domain/services/capture_text_parser.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 自动记账阶段一：文本解析 → 去重 → 落库。
///
/// 【为什么这些断言写得这么具体】这一层是把「屏幕上那堆字」翻成「一笔钱」，
/// 一旦偏了，用户看到的是一笔金额正确但方向反了、或者多记一遍的账。
/// 每条用例都对应一个真实支付页上会出现的排版。
CaptureCandidate _cand(String text, {String pkg = 'com.tencent.mm'}) =>
    CaptureCandidate(
      rawText: text,
      packageName: pkg,
      capturedAtMs: 1700000000000,
    );

const List<CategoryModel> _categories = <CategoryModel>[
  CategoryModel(
    id: 'cat-food',
    name: '餐饮',
    type: CategoryType.expense,
    sortOrder: 10,
  ),
  CategoryModel(
    id: 'cat-taxi',
    name: '交通',
    type: CategoryType.expense,
    sortOrder: 20,
  ),
  CategoryModel(
    id: 'cat-salary',
    name: '工资',
    type: CategoryType.income,
    sortOrder: 30,
  ),
];

const List<AccountModel> _accounts = <AccountModel>[
  AccountModel(
    id: 'acc-wechat',
    name: '微信钱包',
    balanceCents: 100000,
    createdAt: 1,
  ),
  AccountModel(
    id: 'acc-alipay',
    name: '支付宝',
    balanceCents: 50000,
    createdAt: 2,
  ),
];

void main() {
  group('金额抽取', () {
    test('带货币符号的金额按符号优先', () {
      expect(CaptureTextParser.extractCents('支付成功 ￥28.50 收款方：便利店'), 2850);
      expect(CaptureTextParser.extractCents('付款 ¥12 商户：地铁'), 1200);
    });

    test('「元」字金额在没有符号时生效', () {
      expect(CaptureTextParser.extractCents('付款成功 12.00元 商户：地铁'), 1200);
    });

    test('独立的两位小数也能认（无符号无单位）', () {
      expect(CaptureTextParser.extractCents('转账 88.00 已到账'), 8800);
    });

    test('时间戳里的数字不算金额', () {
      // 12:30:45 与 2024-11-06 都在噪声表里，抹掉之后没有金额。
      expect(CaptureTextParser.extractCents('12:30:45 支付设置'), isNull);
      expect(CaptureTextParser.extractCents('2024-11-06 银行卡 尾号1234'), isNull);
    });

    test('小数换算全程整数，不经过浮点', () {
      expect(CaptureTextParser.centsOfDecimal('0.1'), 10);
      expect(CaptureTextParser.centsOfDecimal('1.005'), isNull);
      expect(CaptureTextParser.centsOfDecimal('12345678.00'), isNull);
      expect(CaptureTextParser.centsOfDecimal('28'), 2800);
      expect(CaptureTextParser.centsOfDecimal('28.5'), 2850);
    });
  });

  group('方向与分类', () {
    test('付款按支出，且能对上「吃饭」这类口语分类', () {
      final CaptureDraft? d = const CaptureTextParser(
        categories: _categories,
        accounts: _accounts,
      ).parse(_cand('微信支付 支付成功 ￥28.50 收款方：楼下小饭馆 吃饭'));
      expect(d, isNotNull);
      expect(d!.isExpense, isTrue);
      expect(d.amountCents, 2850);
      expect(d.categoryName, '餐饮');
      expect(d.accountName, '微信钱包');
    });

    test('「收款到账」判成收入', () {
      final CaptureDraft? d = const CaptureTextParser(
        categories: _categories,
        accounts: _accounts,
      ).parse(_cand('微信支付 收款到账 ￥200.00 来自：小李'));
      expect(d, isNotNull);
      expect(d!.isExpense, isFalse);
      expect(d.amountCents, 20000);
    });

    test('收益、优惠券这类文案不出草稿', () {
      final CaptureTextParser p = const CaptureTextParser(
        categories: _categories,
        accounts: _accounts,
      );
      expect(p.parse(_cand('余额宝收益 0.03 元')), isNull);
      expect(p.parse(_cand('优惠券 5.00 元 已到账')), isNull);
    });

    test('没有金额的页面不出草稿', () {
      final CaptureTextParser p = const CaptureTextParser(
        categories: _categories,
        accounts: _accounts,
      );
      expect(p.parse(_cand('微信 聊天 你好在吗')), isNull);
    });

    test('分类与账户都猜对时置信度为高', () {
      final CaptureDraft? d = const CaptureTextParser(
        categories: _categories,
        accounts: _accounts,
      ).parse(_cand('微信支付 付款成功 ￥18.00 打车'));
      expect(d!.confidence, CaptureConfidence.high);
      expect(d.categoryName, '交通');
    });
  });

  group('去重', () {
    test('指纹相同的短时重复会被判重', () {
      final CaptureDeduplicator dedup = CaptureDeduplicator();
      const CaptureDraft draft = CaptureDraft(
        amountCents: 2850,
        isExpense: true,
        note: '楼下便利店',
        packageName: 'com.tencent.mm',
        rawText: '支付成功 ￥28.50',
        capturedAtMs: 1000,
        confidence: CaptureConfidence.high,
      );
      expect(dedup.isDuplicate(draft), isFalse);
      dedup.remember(draft);
      expect(dedup.isDuplicate(draft), isTrue);
      dedup.reset();
      expect(dedup.isDuplicate(draft), isFalse);
    });

    test('金额不同不算重复', () {
      final CaptureDeduplicator dedup = CaptureDeduplicator();
      const CaptureDraft a = CaptureDraft(
        amountCents: 2850,
        isExpense: true,
        note: '',
        packageName: 'com.tencent.mm',
        rawText: 'x',
        capturedAtMs: 1000,
        confidence: CaptureConfidence.high,
      );
      const CaptureDraft b = CaptureDraft(
        amountCents: 2900,
        isExpense: true,
        note: '',
        packageName: 'com.tencent.mm',
        rawText: 'x',
        capturedAtMs: 1000,
        confidence: CaptureConfidence.high,
      );
      dedup.remember(a);
      expect(dedup.isDuplicate(b), isFalse);
    });
  });

  group('引擎与落库', () {
    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
    });

    late Database database;
    final AppDatabase appDb = AppDatabase.instance;

    setUp(() async {
      database = await appDb.open(path: inMemoryDatabasePath);
      await AccountDao(database: database).insert(const AccountModel(
        id: 'acc-wechat',
        name: '微信钱包',
        balanceCents: 100000,
        createdAt: 1,
      ));
      final CategoryDao categories = CategoryDao(database: database);
      await categories.insert(const CategoryModel(
        id: 'cat-food',
        name: '餐饮',
        type: CategoryType.expense,
        sortOrder: 10,
      ));
      await categories.insert(const CategoryModel(
        id: 'cat-taxi',
        name: '交通',
        type: CategoryType.expense,
        sortOrder: 20,
      ));
    });

    tearDown(() async {
      await appDb.resetForTest();
    });

    // 【V44：源头白名单在引擎里】判据是包名，判得比文案早。放在这一层
    // 是因为「模拟捕获」的候选根本不经过原生，原生那道闸兜不住它。
    test('开着「只记付款」时，别的 App 的候选一律拒绝', () {
      final AutoCaptureEngine engine =
          AutoCaptureEngine(transactions: TransactionDao(database: database));
      final AutoCaptureOutcome out = engine.interpret(
        _cand('淘宝 支付成功 实付款 ￥129.00', pkg: 'com.taobao.taobao'),
        categories: _categories,
        accounts: _accounts,
        defaults: const AssistantDefaults(),
      );
      expect(out.draft, isNull);
      expect(out.reason, '只记微信 / 支付宝的付款');
    });

    /// V46 起「只记付款」只有一颗闸：关掉它不再退回「所有 App 都记」，
    /// 而是整条链路停摆 —— 用户要的是一颗能一把掐断的开关，不是两个模式。
    test('关掉「只记付款」之后什么都不记，连微信也不记', () {
      final AutoCaptureEngine engine =
          AutoCaptureEngine(transactions: TransactionDao(database: database));
      final AutoCaptureOutcome free = engine.interpret(
        _cand('淘宝 支付成功 实付款 ￥129.00', pkg: 'com.taobao.taobao'),
        categories: _categories,
        accounts: _accounts,
        defaults: const AssistantDefaults(),
        payOnly: false,
      );
      expect(free.draft, isNull);
      final AutoCaptureOutcome wechat = engine.interpret(
        _cand('微信支付 支付成功 ￥28.50 收款方 便利店'),
        categories: _categories,
        accounts: _accounts,
        defaults: const AssistantDefaults(),
        payOnly: false,
      );
      expect(wechat.draft, isNull);
    });
    test('模拟捕获的包名不受白名单影响', () {
      final AutoCaptureEngine engine =
          AutoCaptureEngine(transactions: TransactionDao(database: database));
      final AutoCaptureOutcome out = engine.interpret(
        _cand('微信支付 支付成功 ￥28.50 收款方 便利店', pkg: 'com.jisuzhang.ledger.simulate'),
        categories: _categories,
        accounts: _accounts,
        defaults: const AssistantDefaults(),
      );
      expect(out.hasDraft, isTrue);
    });

    test('识别不出金额时给出原因而不是静默 null', () {
      final AutoCaptureEngine engine =
          AutoCaptureEngine(transactions: TransactionDao(database: database));
      final AutoCaptureOutcome out = engine.interpret(
        _cand('微信 聊天 你好'),
        categories: _categories,
        accounts: _accounts,
        defaults: const AssistantDefaults(),
      );
      expect(out.draft, isNull);
      expect(out.reason, isNotNull);
      expect(out.reason!.isNotEmpty, isTrue);
    });

    test('账户猜不出来时用默认账户兜底', () {
      final AutoCaptureEngine engine =
          AutoCaptureEngine(transactions: TransactionDao(database: database));
      final AutoCaptureOutcome out = engine.interpret(
        _cand('付款成功 ￥28.50 吃饭'),
        categories: _categories,
        accounts: _accounts,
        defaults: const AssistantDefaults(accountId: 'acc-wechat'),
      );
      expect(out.hasDraft, isTrue);
      expect(out.draft!.accountId, 'acc-wechat');
      expect(out.draft!.categoryId, 'cat-food');
    });

    test('连续两条同样的候选，第二条判重', () {
      final AutoCaptureEngine engine =
          AutoCaptureEngine(transactions: TransactionDao(database: database));
      const AssistantDefaults defaults =
          AssistantDefaults(accountId: 'acc-wechat');
      final AutoCaptureOutcome first = engine.interpret(
        _cand('付款成功 ￥28.50 吃饭'),
        categories: _categories,
        accounts: _accounts,
        defaults: defaults,
      );
      expect(first.hasDraft, isTrue);
      final AutoCaptureOutcome second = engine.interpret(
        _cand('付款成功 ￥28.50 吃饭'),
        categories: _categories,
        accounts: _accounts,
        defaults: defaults,
      );
      expect(second.isDuplicate, isTrue);
    });

    test('确认后落库，来源标记为自动捕获', () async {
      final TransactionDao dao = TransactionDao(database: database);
      final AutoCaptureEngine engine = AutoCaptureEngine(transactions: dao);
      final AutoCaptureOutcome out = engine.interpret(
        _cand('付款成功 ￥28.50 吃饭'),
        categories: _categories,
        accounts: _accounts,
        defaults: const AssistantDefaults(accountId: 'acc-wechat'),
      );
      final String id = await engine.commit(out.draft!);
      final TransactionModel? saved = await dao.getById(id);
      expect(saved, isNotNull);
      expect(saved!.amountCents, 2850);
      expect(saved.sourceType, TransactionSource.autoCapture);
      expect(saved.type, TransactionType.expense);
      expect(saved.categoryId, 'cat-food');
    });

    test('没有账户时拒绝落库，且不写脏数据', () async {
      final TransactionDao dao = TransactionDao(database: database);
      final AutoCaptureEngine engine = AutoCaptureEngine(transactions: dao);
      final AutoCaptureOutcome out = engine.interpret(
        _cand('付款成功 ￥28.50 吃饭'),
        categories: _categories,
        accounts: const <AccountModel>[],
        defaults: const AssistantDefaults(),
      );
      expect(out.draft!.accountId, isNull);
      await expectLater(engine.commit(out.draft!), throwsStateError);
      expect(await dao.count(), 0);
    });
  });

  // ------------------------------------------------------------------
  // 阶段二：电商与高频支付场景
  // ------------------------------------------------------------------

  /// 电商页会同时出现成交价与标价，所以这一组多放两个分类。
  const List<CategoryModel> shopCategories = <CategoryModel>[
    CategoryModel(
      id: 'cat-shop',
      name: '购物',
      type: CategoryType.expense,
      sortOrder: 10,
    ),
    CategoryModel(
      id: 'cat-daily',
      name: '日用',
      type: CategoryType.expense,
      sortOrder: 20,
    ),
    CategoryModel(
      id: 'cat-food',
      name: '餐饮',
      type: CategoryType.expense,
      sortOrder: 30,
    ),
  ];

  CaptureDraft? parseDraft(
    String text, {
    String pkg = 'com.tencent.mm',
    List<CategoryModel> categories = shopCategories,
    bool payOnly = true,
  }) {
    return CaptureTextParser(
      categories: categories,
      accounts: _accounts,
      packageName: pkg,
      payOnly: payOnly,
    ).parse(_cand(text, pkg: pkg));
  }

  group('电商成交页 · 金额分层', () {
    test('实付款优先于原价，干扰金额不参与兜底', () {
      const String text = '淘宝 支付成功 实付款 ￥129.00 原价 ￥299.00 满减 ￥30.00';
      // 兜底扫描时干扰标签后面的金额整条剔除，只剩成交价一个候选。
      expect(
        CaptureTextParser.amountCandidates(text, shopping: true),
        <int>[12900],
      );
      // 关掉购物过滤时三个都在 —— 说明剔除确实是 shopping 起的作用，
      // 而不是那两条金额压根没被扫到。
      expect(
        CaptureTextParser.amountCandidates(text).length,
        greaterThan(1),
      );
      final CaptureDraft? d = parseDraft(text, pkg: 'com.taobao.taobao');
      expect(d, isNotNull);
      expect(d!.amountCents, 12900);
    });
    test('锚点在金额之后也能对上（原价写在前）', () {
      final CaptureDraft? d =
          parseDraft('淘宝 原价 ￥299.00 实付款 ￥129.00', pkg: 'com.taobao.taobao');
      expect(d!.amountCents, 12900);
    });
    test('四位整数金额不被当成订单号抹掉', () {
      // 「[0-9]{4,}」曾把 2999.00 整段吃掉，解析直接返回 null。
      final CaptureDraft? d = parseDraft('京东 订单实付 ￥2999.00 商品名称：蓝牙耳机');
      expect(d, isNotNull);
      expect(d!.amountCents, 299900);
    });
  });

  group('电商成交页 · 场景否决', () {
    test('待付款与立即支付不出草稿', () {
      expect(parseDraft('京东 待付款 ￥199.00 立即支付'), isNull);
    });
    test('购物车与去结算不出草稿', () {
      expect(
        parseDraft('淘宝 购物车 合计 ￥88.00 去结算', pkg: 'com.taobao.taobao'),
        isNull,
      );
    });
    test('退款进行中不出草稿', () {
      expect(
        parseDraft('拼多多 申请退款 退款中 ￥49.90', pkg: 'com.xunmeng.pinduoduo'),
        isNull,
      );
    });
    test('退款到账按收入出草稿', () {
      final CaptureDraft? d = parseDraft('支付宝 退款成功 ￥49.90 原路退回');
      expect(d, isNotNull);
      expect(d!.isExpense, isFalse);
      expect(d.amountCents, 4990);
    });
  });

  group('拼多多 · 只认完成态', () {
    test('商品详情页满屏价签，一条都不出', () {
      // 真机上这一屏能凑出「支付」「消费」这种弱锚点，金额还有三个。
      expect(
        parseDraft(
          '拼多多 限时秒杀 ￥9.90 单独购买 ¥8.80 发起拼单 已拼 3 件 省 ¥12 立即支付',
          pkg: 'com.xunmeng.pinduoduo',
        ),
        isNull,
      );
    });
    test('砍价页与拼单列表不出', () {
      expect(
        parseDraft(
          '拼多多 砍价免费拿 还差 ¥3.20 已砍 ￥56.80 邀请好友',
          pkg: 'com.xunmeng.pinduoduo',
        ),
        isNull,
      );
    });
    test('支付成功页出卡，取实付款而不是商品总价', () {
      final CaptureDraft? d = parseDraft(
        '拼多多 支付成功 商品总价 ¥11.79 实付款 ¥10.88 待发货',
        pkg: 'com.xunmeng.pinduoduo',
      );
      expect(d, isNotNull);
      expect(d!.amountCents, 1088);
      expect(d.needsReview, isFalse);
    });
    test('拼单成功也算完成态', () {
      final CaptureDraft? d = parseDraft(
        '拼多多 拼单成功 实付 ￥68.00 等待发货',
        pkg: 'com.xunmeng.pinduoduo',
      );
      expect(d, isNotNull);
      expect(d!.amountCents, 6800);
    });
    test('只有优惠额贴在完成态动词旁边时，整单放弃', () {
      // 宁漏不错：动词后 24 字内唯一一个数还带着「共优惠」，不能当实付。
      expect(
        parseDraft(
          '拼多多 支付成功 共优惠 ¥4.32',
          pkg: 'com.xunmeng.pinduoduo',
        ),
        isNull,
      );
    });
    test('先用后付且货已发出，照旧记一笔', () {
      final CaptureDraft? d = parseDraft(
        '拼多多 先用后付 实付 ¥0.00 确认收货后付款 已发货 商品价 ¥10.88',
        pkg: 'com.xunmeng.pinduoduo',
      );
      expect(d, isNotNull);
      expect(d!.amountCents, 1088);
    });
    test('别的平台不受严格模式牵连', () {
      // 弱锚点「消费」在微信里照样算数 —— 严格模式只挂在拼多多画像上。
      final CaptureDraft? d = parseDraft('微信支付 消费 ￥32.00');
      expect(d, isNotNull);
      expect(d!.amountCents, 3200);
    });
  });
  group('电商成交页 · 待核与提示', () {
    test('多个金额且无强锚点时标待核', () {
      final CaptureDraft? d = parseDraft('微信支付 ￥28.50 ￥6.00 谢谢惠顾');
      expect(d, isNotNull);
      expect(d!.needsReview, isTrue);
      expect(d.pendingReason, contains('多个金额'));
    });
    test('有强锚点时两个金额也算确定', () {
      final CaptureDraft? d = parseDraft(
        '淘宝 实付款 ￥129.00 原价 ￥299.00',
        pkg: 'com.taobao.taobao',
      );
      expect(d!.needsReview, isFalse);
    });
    test('平台画像在文案无线索时兜底分类', () {
      final CaptureDraft? d =
          parseDraft('淘宝 支付成功 ￥129.00', pkg: 'com.taobao.taobao');
      expect(d!.categoryName, '购物');
      expect(d.platformLabel, '淘宝');
    });
    // 【为什么文案里不写平台名】真实支付页不会把 App 名打在页面上，
    // 而「淘宝」「京东」这两个词本身就在购物的口语词表里 —— 写进样本
    // 会让这条用例变成「同义词压过同义词」，测不出平台画像的优先级。
    test('文案给了分类词时平台画像不抢', () {
      final CaptureDraft? d =
          parseDraft('支付成功 ￥32.00 奶茶', pkg: 'com.taobao.taobao');
      expect(d!.categoryName, '餐饮');
    });
  });

  group('备注提炼', () {
    test('商户标签后面的字优先', () {
      final CaptureDraft? d = parseDraft('支付成功 ￥28.50 商户全称：星巴克咖啡');
      expect(d!.note, '星巴克咖啡');
    });
    test('商品标签后面取商品名，且不混进金额', () {
      final CaptureDraft? d = parseDraft('京东 订单实付 ￥2999.00 商品名称：蓝牙耳机');
      expect(d!.note, '蓝牙耳机');
    });
    test('没有标签时抹词兜底，不留成交词', () {
      final CaptureDraft? d = parseDraft('扫码付 ￥12.00 便利店');
      expect(d!.note, contains('便利店'));
      expect(d.note.contains('扫码付'), isFalse);
    });
    test('标签值尾巴上的分类口语词被清掉', () {
      final CaptureDraft? d = parseDraft('微信支付 支付成功 ￥28.50 收款方：楼下小饭馆 吃饭');
      expect(d!.note, '楼下小饭馆');
    });
  });

  // 【这一组是真机事故的回归】无障碍上报的是「成交锚点上下五行」的分行文本，
  // 而修复前它上报整屏一段，于是首页的本月支出合计、流水页的汇总数、
  // 花呗的待还金额、余额宝的可用余额全都弹了记账卡。这里逐条钉住。
  group('真机误判 · 浏览页一律不弹框', () {
    test('App 首页的本月支出合计不出草稿', () {
      expect(
        parseDraft('记账 12月5日 星期六\n个人中心 搜索\n本月支出\n¥13129.50\n最近记账'),
        isNull,
      );
    });
    test('流水明细页的汇总数不出草稿', () {
      expect(
        parseDraft('总览 明细 排行 流水\n流水明细 46 笔\n¥16777.62'),
        isNull,
      );
    });
    test('花呗还款选择页的待还金额不出草稿', () {
      expect(
        parseDraft('花呗 12月账单还款\n最低还款，先还一点\n剩余随时还\n14.75'),
        isNull,
      );
    });
    test('余额宝资产页的可用余额不出草稿', () {
      expect(
        parseDraft('余额宝\n可用 1882.74\n攒着\n昨日收益 0.03'),
        isNull,
      );
    });
  });

  group('真机成交 · 分行文本', () {
    test('微信支付成功页只取实付金额与商户', () {
      final CaptureDraft? d = parseDraft(
        '微信支付\n支付成功\n静水（**华）\n¥5.50\n捐0.50元建乡村小学图书角\n完成',
      );
      expect(d, isNotNull);
      expect(d!.amountCents, 550);
      expect(d.note, contains('静水'));
    });
    test('支付宝成交页重复金额不算多金额待核', () {
      final CaptureDraft? d = parseDraft(
        '支付宝\n支付成功\n¥7000.00\n金六福珠宝\n¥7000.00\n付款方式 网商银行储蓄卡(0242)',
      );
      expect(d!.amountCents, 700000);
      expect(d.note, '金六福珠宝');
    });
    test('抖音立减优惠不算实付', () {
      final CaptureDraft? d = parseDraft(
        '抖音\n支付成功\n¥15.50\n立减优惠 -¥0.50\n收款方 顺丰速运\n支付方式 招商银行储蓄卡(4438)',
      );
      expect(d!.amountCents, 1550);
      expect(d.note, '顺丰速运');
    });
    test('淘宝账单详情页取金额但标待核', () {
      final CaptureDraft? d = parseDraft(
          '账单详情\n-38.16\n交易成功\n支付时间 2026-05-31 19:02:32\n商品说明 蜜雪冰城(新时代综合市场店)外卖订单');
      expect(d!.amountCents, 3816);
      expect(d.needsReview, isTrue);
      expect(d.pendingReason, contains('账单详情'));
      expect(d.note, contains('蜜雪冰城'));
    });
    test('多行却找不到商户行时备注留空，拼不出半句话', () {
      final CaptureDraft? d = parseDraft(
        '支付成功\n¥25.54\nMastercard银行卡(3238)\n今日下单奖励\n完成',
      );
      expect(d, isNotNull);
      expect(d!.amountCents, 2554);
      expect(d.note, isEmpty);
    });
  });

  group('先用后付 · 拼团 · 同单不重记', () {
    // 【这三段文案是真机截图逐字抄下来的】先用后付订单页上「实付:¥0」是占位符，
    // 真正要记的金额印在标题下面那一行，紧挨着它的却是「补贴后共优惠¥4.32」。
    // 旧逻辑把优惠额当实付，弹过 ¥2.72 和 ¥1.31 两张错卡。
    const String sweetPotato = '订单详情'
        '\n村婆婆官方旗舰店'
        '\n商家已发货'
        '\n4.5斤冰淇淋红薯'
        '\n补贴后共优惠¥4.32'
        '\n先用后付 实付:¥0'
        '\n售中，暂时不会确认收货并自动付款'
        '\n¥10.88'
        '\n订单号 261204-575222617622787';
    const String roastDuck = '订单详情'
        '\n姚二妮美食精选店'
        '\n已签收 比承诺时间早1天送达'
        '\n800克脆皮烤鸭'
        '\n大促后共优惠¥2.01'
        '\n先用后付 实付:¥0'
        '\n7天19小时后，自动确认收货并付款'
        '\n¥11.79';
    const String groupBuying = '拼团中'
        '\n可口可乐550ml*24'
        '\n¥10.5'
        '\n仅剩23时59分33秒'
        '\n再邀2人拼单'
        '\n取消订单 直接免拼 再邀2人拼单';

    test('先用后付：取真实金额，不取优惠额（红薯 10.88）', () {
      final CaptureDraft? d = parseDraft(sweetPotato, pkg: 'com.taobao.taobao');
      expect(d, isNotNull);
      expect(d!.amountCents, 1088);
      expect(d.isExpense, isTrue);
      expect(d.orderNo, '261204-575222617622787');
      // 备注要落在店铺名上：「订单详情」「订单号」都是页面标题，不是商户。
      expect(d.note, '村婆婆官方旗舰店');
    });

    test('先用后付：烤鸭那一单取到 11.79', () {
      final CaptureDraft? d = parseDraft(roastDuck, pkg: 'com.taobao.taobao');
      expect(d, isNotNull);
      expect(d!.amountCents, 1179);
      expect(d.note, '姚二妮美食精选店');
    });

    test('先用后付有真金白银时照常取锚点后的数', () {
      // 定金已付的场景：锚点后面不是 0，第一层就该命中，不该滑到别处。
      expect(
        CaptureTextParser.extractPayLaterCents('先用后付 实付:¥5.00 定金已付'),
        500,
      );
    });

    test('拼团待成团页整页否决：钱还没出去', () {
      // 直接付款的拼团会跳去微信，那一笔由微信的支付成功页报上来；
      // 在这一页再记一次就是同一笔记两遍。先用后付的拼团要等成团才扣，
      // 现在记也早 —— 两种都不该在这一屏出草稿。
      expect(parseDraft(groupBuying, pkg: 'com.taobao.taobao'), isNull);
    });

    test('拼团成功页放行，不被待成团那张表连坐', () {
      final CaptureDraft? d = parseDraft(
        '拼团成功\n可口可乐550ml*24\n实付款 ¥10.50\n已成团，等待发货',
        pkg: 'com.taobao.taobao',
      );
      expect(d, isNotNull);
      expect(d!.amountCents, 1050);
    });

    test('同一张订单隔多久都只记一次（按单号判重）', () {
      final CaptureDeduplicator dedup = CaptureDeduplicator();
      const CaptureDraft first = CaptureDraft(
        amountCents: 1088,
        isExpense: true,
        note: '村婆婆官方旗舰店',
        packageName: 'com.taobao.taobao',
        rawText: 'x',
        capturedAtMs: 1700000000000,
        orderNo: '261204-575222617622787',
        confidence: CaptureConfidence.high,
      );
      // 隔了六小时再报上来一次 —— 商家发货、物流更新、用户切回来看一眼。
      const CaptureDraft later = CaptureDraft(
        amountCents: 1088,
        isExpense: true,
        note: '村婆婆官方旗舰店',
        packageName: 'com.taobao.taobao',
        rawText: 'x',
        capturedAtMs: 1700021600000,
        orderNo: '261204-575222617622787',
        confidence: CaptureConfidence.high,
      );
      expect(dedup.isDuplicate(first), isFalse);
      expect(dedup.isDuplicate(later), isTrue);
    });

    test('不同订单号即便同额同方向也是两笔', () {
      final CaptureDeduplicator dedup = CaptureDeduplicator();
      const CaptureDraft a = CaptureDraft(
        amountCents: 1088,
        isExpense: true,
        note: '',
        packageName: 'com.taobao.taobao',
        rawText: 'x',
        capturedAtMs: 1700000000000,
        orderNo: '261204-575222617622787',
        confidence: CaptureConfidence.high,
      );
      const CaptureDraft b = CaptureDraft(
        amountCents: 1088,
        isExpense: true,
        note: '',
        packageName: 'com.taobao.taobao',
        rawText: 'x',
        capturedAtMs: 1700000600000,
        orderNo: '261205-575222617622999',
        confidence: CaptureConfidence.high,
      );
      dedup.remember(a);
      expect(dedup.isDuplicate(b), isFalse);
    });

    test('没有订单号时退回指纹去重，且不跨 App', () {
      final CaptureDeduplicator dedup = CaptureDeduplicator();
      const CaptureDraft wechat = CaptureDraft(
        amountCents: 1500,
        isExpense: true,
        note: '',
        packageName: 'com.tencent.mm',
        rawText: 'x',
        capturedAtMs: 1700000000000,
        confidence: CaptureConfidence.high,
      );
      // 同一笔在支付宝侧也报上来（付款人和收款人是同一个人时的典型形态）：
      // 包名不同，指纹不同，不能被吞掉。
      const CaptureDraft alipay = CaptureDraft(
        amountCents: 1500,
        isExpense: true,
        note: '',
        packageName: 'com.eg.android.AlipayGphone',
        rawText: 'x',
        capturedAtMs: 1700000000000,
        confidence: CaptureConfidence.high,
      );
      expect(dedup.isDuplicate(wechat), isFalse);
      expect(dedup.isDuplicate(alipay), isFalse);
    });
  });
  group('金额打分 · 同人收付', () {
    test('优惠额与商品价并存时取商品价', () {
      // 真机红薯单：商品价 10.88，补贴后共优惠 4.32。靠位置取会先撞上优惠额。
      expect(
        CaptureTextParser.extractCents('商品价 ¥10.88 补贴后共优惠 ¥4.32'),
        1088,
      );
      expect(
        CaptureTextParser.extractCents('大促后共优惠 ¥2.01 商品总额 ¥11.79'),
        1179,
      );
    });

    test('三个金额并排时，带符号且靠锚点的那个胜出', () {
      const String screen = '订单详情 原价 15.20 优惠 4.32 实付款 ¥10.88';
      expect(CaptureTextParser.extractCents(screen), 1088);
    });

    test('整屏都是汇总数字时不出金额', () {
      // 本月支出/可用余额/待还都在屏幕噪声表里，打分后全为负，宁可不出卡。
      expect(
        CaptureTextParser.extractCents('本月支出 13129.50 可用 1882.74 待还 903.00'),
        isNull,
      );
    });

    test('付款人与收款人是同一人时，一收一支算同一笔', () {
      // 同一笔钱两端各弹一次：金额相同、方向相反、来源相同。
      final CaptureDraft a = parseDraft('支付成功 ¥58.00 收款方 自己')!;
      final CaptureDraft b = parseDraft('收款成功 ¥58.00 付款方 自己')!;
      expect(a.isExpense, isTrue);
      expect(b.isExpense, isFalse);
      expect(a.fingerprint, b.fingerprint);
    });

    test('不同金额的一收一支仍然是两笔', () {
      final CaptureDraft a = parseDraft('支付成功 ¥58.00 收款方 便利店')!;
      final CaptureDraft b = parseDraft('收款成功 ¥20.00 付款方 张三')!;
      expect(a.fingerprint, isNot(b.fingerprint));
    });
  });

  // 【V42：过程态与零元占位】这一组钉的是三件在真机上撞过的事：
  // ①付款动画每帧都上报，一秒钟能攒十几条「支付中」的候选，条条都长得像成功；
  // ②「支付失败 ¥59.90」里的钱没出去，可 59.90 是页面上真实存在的数字；
  // ③先用后付页把 0 元印成「¥O」这种占位字形，正则认不出。
  group('V42 · 过程态与零元占位', () {
    test('支付中、付款中这类进行时整页不记', () {
      expect(parseDraft('微信支付 支付中 ¥28.50 正在处理'), isNull);
      expect(parseDraft('支付宝 付款中 ¥58.00 请稍候'), isNull);
      expect(parseDraft('转账中 ¥200.00 预计2小时到账'), isNull);
    });
    test('停在验密码那一屏也不记', () {
      expect(parseDraft('支付宝 请输入支付密码 ¥58.00'), isNull);
      expect(parseDraft('微信支付 指纹验证 ¥18.00 请验证指纹'), isNull);
    });
    // 【为什么这两条要成对写】「支付中心」「处理中心」是支付 App 首页上的
    // 入口，几乎每屏都挂着它们。朴素包含会把整类支付页全否掉 —— 前者是
    // 误杀（该记的记不上），后者是漏杀（该否的否不掉），两条一起才钉得住。
    test('支付中心、处理中心是入口词，不当作「正在付」', () {
      final CaptureDraft? a = parseDraft('支付中心 支付成功 ¥28.50 便利店');
      expect(a!.amountCents, 2850);
      final CaptureDraft? b = parseDraft('处理中心 支付成功 ¥18.50 便利店');
      expect(b!.amountCents, 1850);
    });
    test('支付失败页上的金额是没付出去的那个数，整页不记', () {
      expect(parseDraft('微信支付 支付失败 ¥59.90 便利店'), isNull);
      expect(parseDraft('支付宝 扣款失败 ¥59.90 余额不足'), isNull);
    });
    test('已经退款成功的页面带着「支付失败」字样时，仍按收入记', () {
      final CaptureDraft? d = parseDraft('退款成功 ¥49.90 原支付失败已退回');
      expect(d, isNotNull);
      expect(d!.isExpense, isFalse);
      expect(d.amountCents, 4990);
    });
    test('同一个「实付款」印出两个不同的数，标待核并说清原因', () {
      final CaptureDraft? d = parseDraft('淘宝 实付款 ¥129.00 实付款 ¥99.00');
      expect(d, isNotNull);
      expect(d!.needsReview, isTrue);
      expect(d.pendingReason, contains('出现了几种金额'));
    });
    test('¥O 这种零元占位不被认成金额', () {
      expect(CaptureTextParser.extractCents('支付成功 ¥O 便利店'), isNull);
      expect(parseDraft('支付成功 ￥O 便利店'), isNull);
      expect(
        CaptureTextParser.extractPayLaterCents('先用后付 实付:¥O 商品价 ¥10.88'),
        1088,
      );
    });
    test('符号与数字之间被排版拉开空格也认得', () {
      expect(CaptureTextParser.extractCents('支付成功 ¥ 28.50'), 2850);
      expect(CaptureTextParser.extractCents('支付成功 ￥ 128'), 12800);
    });
    test('四位小数只在尾随零时收敛，真认不准的三位照旧放弃', () {
      expect(CaptureTextParser.extractCents('支付成功 ¥10.8800'), 1088);
      expect(CaptureTextParser.extractCents('支付成功 ¥28.505'), isNull);
    });
  });

  // 【V44：只记付款】用户的原话是「自动记账仅支持微信和支付宝的支付，
  // 不支持微信和支付宝的转账、红包等支付方式」以及「其他平台不再自动记账」。
  // 这一组钉三件事：①别的 App 一屏都不进 ②这两个 App 里转账红包不进
  // ③「收款方」这种印在正常付款页上的字不能把消费判成转账。
  group('V44 · 只记付款', () {
    test('放行名单只有微信与支付宝，带进程后缀的也算', () {
      expect(isPayOnlyPackage('com.tencent.mm'), isTrue);
      expect(isPayOnlyPackage('com.tencent.mm:push'), isTrue);
      expect(isPayOnlyPackage('com.eg.android.AlipayGphone'), isTrue);
      expect(isPayOnlyPackage('com.taobao.taobao'), isFalse);
      expect(isPayOnlyPackage('com.jingdong.app.mall'), isFalse);
      expect(isPayOnlyPackage(''), isFalse);
    });
    test('模拟捕获的包名不算真实 App，不能被白名单挡掉', () {
      expect(isSimulatedPackage('com.jisuzhang.ledger.simulate'), isTrue);
      expect(isSimulatedPackage('com.taobao.taobao'), isFalse);
    });
    test('parseDraft 不看只记付款：那颗闸在引擎层，不在解析层', () {
      // 解析层只管「这段文字能不能算出一笔」，包名白名单由 interpret 判。
      // 这条锁住分工，免得以后有人在解析层再补一颗闸。
      final CaptureDraft? d = parseDraft(
        '淘宝 支付成功 实付款 ￥129.00',
        pkg: 'com.taobao.taobao',
        payOnly: false,
      );
      expect(d, isNotNull);
      expect(d!.amountCents, 12900);
    });
    test('微信支付宝的正常付款照记', () {
      final CaptureDraft? a = parseDraft('微信支付 支付成功 ￥28.50 收款方：楼下便利店');
      expect(a!.amountCents, 2850);
      expect(a.isExpense, isTrue);
      final CaptureDraft? b = parseDraft(
        '支付宝 付款成功 ￥58.00 商户：地铁',
        pkg: 'com.eg.android.AlipayGphone',
      );
      expect(b!.amountCents, 5800);
    });
    // 【为什么「收款方」这条要单独立一例】微信付款成功页上就印着这四个字。
    // 一旦把「收款」收进转账词表，每一笔正常付款都会被判成转账 —— 这是
    // 最容易在实现时手滑踩的一脚，所以拿它单独守一条线。
    test('付款页上的「收款方」不是转账', () {
      final CaptureDraft? d = parseDraft('微信支付 ￥18.00 支付成功 收款方 张三');
      expect(d, isNotNull);
      expect(d!.isExpense, isTrue);
    });
    test('转账、红包、收款码、提现整页不记', () {
      expect(parseDraft('微信 转账给张三 ￥500.00 已转账'), isNull);
      expect(parseDraft('微信 发红包 ￥200.00 恭喜发财'), isNull);
      expect(parseDraft('支付宝 收钱码 收款 ￥88.00'), isNull);
      expect(parseDraft('微信 零钱提现 ￥1000.00 提现到银行卡'), isNull);
      expect(parseDraft('支付宝 群收款 ￥120.00 3人已付'), isNull);
    });
    // 【放行条件不能太宽】转账页面也可能写着「支付成功」，但那是支付密码
    // 验过了，不是消费成了。只有出现实付款/支付成功这类完成态锚点、
    // 且没有转账词时才按消费走 —— 两条都在上面那条用例里反着测了。
    test('转账页面上带完成态锚点时才按消费记', () {
      final CaptureDraft? d = parseDraft('微信 支付成功 ￥88.00 群收款 张三已付');
      expect(d, isNotNull);
      expect(d!.amountCents, 8800);
    });
  });

  // V52：个人收款页上那笔 0.01。
  //
  // 用户截图里是微信的「支付成功」页：绿色勾 + 支付成功 + 王小明（**明）
  // + ¥0.01 + 灰色「完成」。它和普通商户付款页只差一处 —— 收款方是个人
  // 名字而不是商户名。这条守的就是「个人收款方不该被当成转账」。
  group('V52 · 个人收款页的 0.01', () {
    test('个人名字做收款方时仍然是一笔支出', () {
      final CaptureDraft? d = parseDraft('支付成功\n王小明（**明）\n¥0.01\n完成');
      expect(d, isNotNull);
      expect(d!.amountCents, 1);
      expect(d.isExpense, isTrue);
    });

    test('整屏塞进一段长文本（微信 contentDescription）也能认出来', () {
      final CaptureDraft? d = parseDraft('支付成功 王小明（**明） ¥0.01 完成 微信支付 零钱');
      expect(d, isNotNull);
      expect(d!.amountCents, 1);
    });

    test('一分钱不会被当成 0 元占位符丢掉', () {
      // isReady 的判据是 amountCents > 0，1 分必须过得去。
      final CaptureDraft? d = parseDraft('微信支付\n支付成功\n¥0.01');
      expect(d, isNotNull);
      expect(d!.amountCents, 1);
      expect(d.isReady, isTrue);
    });
  });

  group('负号金额', () {
    test('带负号的金额按绝对值入账', () {
      expect(CaptureTextParser.extractCents('-38.16 交易成功'), 3816);
      expect(CaptureTextParser.extractCents('-¥0.50 立减优惠'), 50);
    });
  });
}

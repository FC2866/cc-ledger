import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/ai_assistant/domain/models/parsed_intent.dart';
import 'package:ledger/features/ai_assistant/domain/parsers/local_rule_parser.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/domain/brand_lexicon.dart';
import 'package:ledger/features/transactions/domain/category_cues.dart';

/// 规则解析器的口语层测试（V31）。
///
/// 起因是一个真实报障：「今天花了15吃饭」被判成未分类，卡片上只有一行
/// 灰字，用户点「记下来」也按不动。预置分类叫「餐饮」，用户嘴里说的是
/// 「吃饭」—— 字面匹配必然落空。
///
/// 这里守四件事：
/// 1. 口语词能落到对应分类；
/// 2. 明写了分类名时不被同义词表抢走；
/// 3. 用户改过分类名之后，同义词表**失效**而不是认错；
/// 4. 认不出金额时返回 null，绝不返回 0。
void main() {
  final int nowMs = DateTime(2026, 12, 5, 12).millisecondsSinceEpoch;

  const List<AccountModel> accounts = <AccountModel>[
    AccountModel(id: 'acc-wechat', name: '微信钱包', balanceCents: 0, createdAt: 1),
    AccountModel(id: 'acc-bank', name: '招商银行', balanceCents: 0, createdAt: 1),
  ];

  const List<CategoryModel> seedCategories = <CategoryModel>[
    CategoryModel(
        id: 'c-food', name: '餐饮', type: CategoryType.expense, sortOrder: 10),
    CategoryModel(
        id: 'c-traffic', name: '交通', type: CategoryType.expense, sortOrder: 20),
    CategoryModel(
        id: 'c-shop', name: '购物', type: CategoryType.expense, sortOrder: 30),
    CategoryModel(
        id: 'c-home', name: '居住', type: CategoryType.expense, sortOrder: 40),
    CategoryModel(
        id: 'c-fun', name: '娱乐', type: CategoryType.expense, sortOrder: 50),
    CategoryModel(
        id: 'c-med', name: '医疗', type: CategoryType.expense, sortOrder: 60),
    CategoryModel(
        id: 'c-tel', name: '通讯', type: CategoryType.expense, sortOrder: 70),
    CategoryModel(
        id: 'c-salary', name: '工资', type: CategoryType.income, sortOrder: 10),
    CategoryModel(
        id: 'c-parttime',
        name: '兼职收入',
        type: CategoryType.income,
        sortOrder: 20),
    CategoryModel(
        id: 'c-sales', name: '销售收入', type: CategoryType.income, sortOrder: 30),
    CategoryModel(
        id: 'c-more-in',
        name: '其他收入',
        type: CategoryType.income,
        sortOrder: 90),
  ];

  LocalRuleParser parser([List<CategoryModel>? categories]) => LocalRuleParser(
        categories: categories ?? seedCategories,
        accounts: accounts,
        nowMs: nowMs,
      );

  group('口语词归到分类', () {
    test('「今天花了15吃饭」认成餐饮 15 元', () {
      final ParsedIntent intent = parser().parse('今天花了15吃饭');
      expect(intent.type, AssistantIntentType.recordTransaction);
      expect(intent.amountCents, 1500);
      expect(intent.isExpense, isTrue);
      expect(intent.categoryId, 'c-food');
      expect(intent.categoryName, '餐饮');
    });

    test('「打车 16」认成交通', () {
      final ParsedIntent intent = parser().parse('打车 16');
      expect(intent.categoryId, 'c-traffic');
      expect(intent.amountCents, 1600);
    });

    test('「加油 200」认成交通', () {
      expect(parser().parse('加油 200').categoryId, 'c-traffic');
    });

    test('「买菜 32」认成购物', () {
      expect(parser().parse('买菜 32').categoryId, 'c-shop');
    });

    test('「房租 2500」认成居住', () {
      expect(parser().parse('房租 2500').categoryId, 'c-home');
    });

    test('「电影票 45」认成娱乐', () {
      expect(parser().parse('电影票 45').categoryId, 'c-fun');
    });

    test('「买药 28」认成医疗', () {
      expect(parser().parse('买药 28').categoryId, 'c-med');
    });

    test('「充话费 50」认成通讯', () {
      expect(parser().parse('充话费 50').categoryId, 'c-tel');
    });

    test('「工资到账 8000」认成收入', () {
      final ParsedIntent intent = parser().parse('工资到账 8000');
      expect(intent.isExpense, isFalse);
      expect(intent.categoryId, 'c-salary');
      expect(intent.amountCents, 800000);
    });
  });

  group('明写分类名优先', () {
    test('「这个月餐饮花了多少」是查账，不被同义词抢', () {
      final ParsedIntent intent = parser().parse('这个月餐饮花了多少');
      expect(intent.type, AssistantIntentType.queryTransactions);
    });

    test('「午饭 30 记到餐饮」认餐饮', () {
      expect(parser().parse('午饭 30 记到餐饮').categoryId, 'c-food');
    });
  });

  group('改名后同义词表失效而不是认错', () {
    test('把「餐饮」改成「吃饭钱」，同义词表就接不上了', () {
      const List<CategoryModel> renamed = <CategoryModel>[
        CategoryModel(
          id: 'c-food',
          name: '吃饭钱',
          type: CategoryType.expense,
          sortOrder: 10,
        ),
      ];
      // 名字一改，表里的 key「餐饮」就对不上任何分类；「打车」也不该
      // 因此被塞到「吃饭钱」上 —— 宁可返回 null 让用户自己选。
      final ParsedIntent intent = parser(renamed).parse('打车 16');
      expect(intent.categoryId, isNull);
      expect(intent.type, AssistantIntentType.recordTransaction);
    });

    test('改名后写对了新名字仍然能认', () {
      const List<CategoryModel> renamed = <CategoryModel>[
        CategoryModel(
          id: 'c-food',
          name: '吃饭钱',
          type: CategoryType.expense,
          sortOrder: 10,
        ),
      ];
      expect(parser(renamed).parse('吃饭钱 20').categoryId, 'c-food');
    });
  });

  // 【这一组是用户报障的回归】「吃鸭腿饭花了50块钱」认出了 50 元、
  // 认对了支出、备注也写成了「吃鸭腿饭」，唯独分类挂着「未分类」——
  // 因为词表里没有「鸭腿饭」这三个字。中文餐食名是自由拼的，词表永远
  // 差一个，所以补了两条不靠词汇表的路：动词（吃/喝 + 宾语）与后缀（…饭）。
  group('动词与后缀兜住词表外的吃食', () {
    test('「吃鸭腿饭花了50块钱」认成餐饮 50 元', () {
      final ParsedIntent intent = parser().parse('吃鸭腿饭花了50块钱');
      expect(intent.type, AssistantIntentType.recordTransaction);
      expect(intent.amountCents, 5000);
      expect(intent.isExpense, isTrue);
      expect(intent.categoryId, 'c-food');
      expect(intent.categoryName, '餐饮');
    });

    test('动词和宾语隔着量词也认：「吃了两碗面 20」', () {
      expect(parser().parse('吃了两碗面 20').categoryId, 'c-food');
    });

    test('一个字都没有动词，靠后缀认：「鸭腿饭 50」', () {
      expect(parser().parse('鸭腿饭 50').categoryId, 'c-food');
    });

    test('后缀法也认汉堡、粥这类词表外的名字', () {
      expect(parser().parse('香辣鸡腿堡 19').categoryId, 'c-food');
      expect(parser().parse('皮蛋瘦肉粥 8').categoryId, 'c-food');
    });

    test('动词后面紧跟金额时不猜分类：「吃了 50」', () {
      // 只说了花多少钱，没说是吃的什么。这里认餐饮是猜，挂「未分类」
      // 让用户点一下才对 —— 猜错的分类会一路污染排行。
      expect(parser().parse('吃了 50').categoryId, isNull);
    });

    test('「吃亏」「饭卡」「饭圈」不算吃饭', () {
      expect(parser().parse('吃亏了 30').categoryId, isNull);
      expect(parser().parse('买饭卡 100').categoryId, isNull);
      expect(parser().parse('饭圈应援 200').categoryId, isNull);
    });

    test('明写的分类名仍然压过动词：「吃药 28 记到医疗」', () {
      expect(parser().parse('吃药 28 记到医疗').categoryId, 'c-med');
    });

    test('收入方向不会被动词层拉走：动词层只管支出', () {
      // V47 起同义词表里有收入分类了，「卖」会落到销售收入 —— 比原来挂
      // 未分类有用。这条守的是方向与「不被 ⑤ 进食动词拉成餐饮」。
      final ParsedIntent intent = parser().parse('卖了两碗面收到 20');
      expect(intent.isExpense, isFalse);
      expect(intent.categoryId, 'c-sales');
    });
  });

  group('金额解析', () {
    test('认不出金额时是 null，不是 0', () {
      final ParsedIntent intent = parser().parse('今天吃饭');
      expect(intent.amountCents, isNull);
    });

    test('中文数字「二十八块」', () {
      expect(parser().parse('午饭 二十八块').amountCents, 2800);
    });

    test('「一百八」是 180 不是 108', () {
      expect(parser().parse('买鞋 一百八').amountCents, 18000);
    });

    test('带小数的「12.5」', () {
      expect(parser().parse('奶茶 12.5').amountCents, 1250);
    });
  });

  group('账户与转账', () {
    test('「微信付的」认成微信钱包', () {
      final ParsedIntent intent = parser().parse('打车 16 微信付的');
      expect(intent.accountId, 'acc-wechat');
    });

    test('「从招商银行转 500 到微信」是转账', () {
      final ParsedIntent intent = parser().parse('从招商银行转 500 到微信');
      expect(intent.type, AssistantIntentType.recordTransfer);
      expect(intent.amountCents, 50000);
    });
  });

  // 一句话问账，账本里不能多出一笔流水。
  //
  // 真实报障（m28154）：「这个月一共支出多少」被判成记账，卡片上挂着
  // 「￥1.00 未分类」。根因是中文金额那条正则把「一」当成了一块钱，
  // 而「多少」这个强查询词又排在金额判定后面，永远轮不到。
  group('问句不能变成记账', () {
    test('「这个月一共支出多少」是查账，不是记 1 元', () {
      final ParsedIntent intent = parser().parse('这个月一共支出多少');
      expect(intent.type, AssistantIntentType.queryTransactions);
      expect(intent.amountCents, isNull);
    });

    test('「今年一共支出多少钱」同上', () {
      final ParsedIntent intent = parser().parse('今年一共支出多少钱');
      expect(intent.type, AssistantIntentType.queryTransactions);
      expect(intent.amountCents, isNull);
    });

    test('「12 月一共花了多少」里的 12 是月份，不是 12 元', () {
      final ParsedIntent intent = parser().parse('12月一共花了多少');
      expect(intent.type, AssistantIntentType.queryTransactions);
      expect(intent.amountCents, isNull);
    });

    test('「这个月吃饭花了多少」是查账，且认出餐饮', () {
      final ParsedIntent intent = parser().parse('这个月吃饭花了多少');
      expect(intent.type, AssistantIntentType.queryTransactions);
      expect(intent.categoryId, 'c-food');
      expect(intent.amountCents, isNull);
    });

    test('「今天花了多少」是查账', () {
      expect(
          parser().parse('今天花了多少').type, AssistantIntentType.queryTransactions);
    });

    test('问句里明写了钱记号就还是记账', () {
      final ParsedIntent intent = parser().parse('这个月一共花了 300 元');
      expect(intent.type, AssistantIntentType.recordTransaction);
      expect(intent.amountCents, 30000);
    });

    test('「一共花了 3000」没有疑问词，是记账', () {
      final ParsedIntent intent = parser().parse('一共花了3000');
      expect(intent.type, AssistantIntentType.recordTransaction);
      expect(intent.amountCents, 300000);
    });

    test('单字「一」不带单位不算金额', () {
      expect(parser().parse('今天吃饭一共').amountCents, isNull);
    });

    test('「一块钱」有单位，照常认成 1 元', () {
      expect(parser().parse('买了瓶水 一块钱').amountCents, 100);
    });
  });

  group('连锁品牌直接落到分类', () {
    test('「在蜜雪冰城买了杯水 6块」是餐饮', () {
      final ParsedIntent intent = parser().parse('在蜜雪冰城买了杯水 6块');
      expect(intent.amountCents, 600);
      expect(intent.categoryId, 'c-food');
    });

    test('「正新鸡排 10块钱」是餐饮', () {
      expect(parser().parse('正新鸡排 10块钱').categoryId, 'c-food');
    });

    test('「去龙歌吃小火锅 58」是餐饮', () {
      expect(parser().parse('去龙歌吃小火锅 58').categoryId, 'c-food');
    });

    test('「老乡鸡 32」是餐饮', () {
      expect(parser().parse('老乡鸡 32').categoryId, 'c-food');
    });

    test('「王者荣耀 充值 68」是娱乐', () {
      expect(parser().parse('王者荣耀 充值 68').categoryId, 'c-fun');
    });

    test('「Steam 买了游戏 98」是娱乐', () {
      expect(parser().parse('Steam 买了游戏 98').categoryId, 'c-fun');
    });

    test('「大参林 39」是医疗（连锁药房）', () {
      expect(parser().parse('大参林 39').categoryId, 'c-med');
    });

    test('明写分类名时品牌不翻案', () {
      // 「蜜雪冰城」指向餐饮，但用户自己写了「娱乐」，那就是娱乐。
      expect(parser().parse('娱乐 蜜雪冰城 6').categoryId, 'c-fun');
    });
  });

  group('词库外的代表性通用词兜底', () {
    test('「油费 200」是交通', () {
      final ParsedIntent intent = parser().parse('油费 200');
      expect(intent.amountCents, 20000);
      expect(intent.categoryId, 'c-traffic');
    });

    test('「挂号费 15」是医疗', () {
      expect(parser().parse('挂号费 15').categoryId, 'c-med');
    });

    test('「水电费 120」是居住', () {
      expect(parser().parse('水电费 120').categoryId, 'c-home');
    });

    test('「宽带 100」是通讯', () {
      expect(parser().parse('宽带 100').categoryId, 'c-tel');
    });

    test('「买了两张演唱会门票 480」是娱乐', () {
      expect(parser().parse('买了两张演唱会门票 480').categoryId, 'c-fun');
    });

    test('明写分类名压过特征词', () {
      // 「小火锅」在餐饮特征词里，但用户写了「住宿」不存在；换个真分类：
      // 用户把它记成「娱乐」，那就是娱乐。
      expect(parser().parse('娱乐 小火锅 58').categoryId, 'c-fun');
    });

    test('进食动词先于特征词，结论一致', () {
      expect(parser().parse('吃了鸡排 12').categoryId, 'c-food');
    });

    test('同义词先命中时按同义词走', () {
      // 「家电」在购物同义词里，③ 层先命中，走不到 ⑦ 特征词层。
      // 长短优先只在同一层内生效，这条记录的是层序而不是词长。
      expect(parser().parse('家电维修 80').categoryId, 'c-shop');
      expect(parser().parse('买家电 899').categoryId, 'c-shop');
    });

    test('什么都没提还是不给分类', () {
      expect(parser().parse('这笔钱 30').categoryId, isNull);
    });
  });

  group('两张表的取值规则', () {
    test('brandCategoryOf 取最长命中', () {
      expect(brandCategoryOf('在蜜雪冰城买了杯水'), '餐饮');
      expect(brandCategoryOf('今天没出门'), isNull);
      expect(brandCategoryOf(''), isNull);
    });

    test('cueCategoryOf 取最长命中', () {
      expect(cueCategoryOf('家电维修 80'), '居住');
      expect(cueCategoryOf('买家电'), '购物');
      expect(cueCategoryOf('今天天气不错'), isNull);
    });
  });
  group('归档分类不参与匹配', () {
    test('归档的「餐饮」不再被认出来', () {
      const List<CategoryModel> archived = <CategoryModel>[
        CategoryModel(
          id: 'c-food',
          name: '餐饮',
          type: CategoryType.expense,
          sortOrder: 10,
          isArchived: true,
        ),
      ];
      expect(parser(archived).parse('午饭 30').categoryId, isNull);
    });
  });

  // V47：一句话是收入还是支出，靠句式认，不靠词表。
  //
  // 起因是两句报障：「我朋友打赌输了，给我转了20块钱」「我姐姐给我发了
  // 200块钱红包」——前者一个收入词都没有，后者里的「红包」在旧表里只有
  // 「红包收」这种中文不成词的组合。两句都被记成了支出 + 未分类。
  //
  // 这里守三件事：
  // 1. 递过来的钱（给我转 / 给我发 / 还我 / 转我）是收入，且落到收入分类；
  // 2. 给出去的钱（我给他转 / 我还他 / 发红包）仍是支出，不能翻案；
  // 3. 收入分类不会被支出分类抢走，反之亦然。
  group('V47 · 收入方向', () {
    test('「我朋友打赌输了，给我转了20块钱」是收入', () {
      final ParsedIntent intent = parser().parse('我朋友打赌输了，给我转了20块钱');
      expect(intent.type, AssistantIntentType.recordTransaction);
      expect(intent.amountCents, 2000);
      expect(intent.isExpense, isFalse);
      expect(intent.categoryId, 'c-more-in');
    });

    test('「我姐姐给我发了200块钱红包」是收入', () {
      final ParsedIntent intent = parser().parse('我姐姐给我发了200块钱红包');
      expect(intent.amountCents, 20000);
      expect(intent.isExpense, isFalse);
      expect(intent.categoryId, 'c-more-in');
    });

    test('「转我 50」「还我 100」都是收入', () {
      expect(parser().parse('转我 50').isExpense, isFalse);
      expect(parser().parse('还我 100').isExpense, isFalse);
      // 这一句含「转账」，但它不是我的账户间搬钱，是进账 —— 要落到记账上，
      // 不能变一张要求填转出账户的转账卡。
      final ParsedIntent gave = parser().parse('张三转账给我 200');
      expect(gave.type, AssistantIntentType.recordTransaction);
      expect(gave.isExpense, isFalse);
    });

    test('「我给他转了20」仍是支出', () {
      // 与「给我转了20」只差一个字，方向相反。句式层靠「给」后面是不是
      // 「我」分开认，靠词表一定错。
      final ParsedIntent intent = parser().parse('我给他转了20');
      expect(intent.amountCents, 2000);
      expect(intent.isExpense, isTrue);
    });

    test('「我还他100」「替他付了30」仍是支出', () {
      expect(parser().parse('我还他100').isExpense, isTrue);
      expect(parser().parse('替他付了30').isExpense, isTrue);
    });

    test('「发红包 200」仍是支出', () {
      // 没说谁给谁时，「发红包」是自己掏钱 —— 缺省落回支出。
      expect(parser().parse('发红包 200').isExpense, isTrue);
    });

    test('工资 / 奖金 / 年终奖落到工资', () {
      expect(parser().parse('工资到账 8000').categoryId, 'c-salary');
      expect(parser().parse('这个月奖金 2000').categoryId, 'c-salary');
      final ParsedIntent intent = parser().parse('年终奖 5000');
      expect(intent.isExpense, isFalse);
      expect(intent.categoryId, 'c-salary');
    });

    test('稿费 / 课时费落到兼职收入', () {
      expect(parser().parse('稿费 300').categoryId, 'c-parttime');
      expect(parser().parse('代课费 120').categoryId, 'c-parttime');
    });

    test('「卖了两台旧手机 400」落到销售收入', () {
      final ParsedIntent intent = parser().parse('卖了两台旧手机 400');
      expect(intent.amountCents, 40000);
      expect(intent.isExpense, isFalse);
      expect(intent.categoryId, 'c-sales');
    });

    test('退款 / 报销 / 利息 / 中奖落到其他收入', () {
      expect(parser().parse('退款 59').categoryId, 'c-more-in');
      expect(parser().parse('报销 320').categoryId, 'c-more-in');
      expect(parser().parse('余额宝利息 12').categoryId, 'c-more-in');
      expect(parser().parse('中奖 500').categoryId, 'c-more-in');
    });

    test('AA收款 / 压岁钱落到其他收入', () {
      expect(parser().parse('AA收款 60').categoryId, 'c-more-in');
      expect(parser().parse('压岁钱 600').categoryId, 'c-more-in');
    });

    test('收入句不会被七个支出分类抢走', () {
      // 「收款」在「销售收入」里，但句子里有「红包」，同义词层按 map 顺序
      // 先到先得 —— 只要落进收入分类就算对，串到餐饮才是错。
      final ParsedIntent intent = parser().parse('群里收红包 88');
      expect(intent.isExpense, isFalse);
      expect(intent.categoryId, isNot('c-food'));
    });

    test('查账问句仍不进记账', () {
      expect(parser().parse('这个月花了多少').type,
          isNot(AssistantIntentType.recordTransaction));
    });
  });

  // V48：收红包的方向。
  //
  // V47 的四步句式里，「领红包 / 收红包 / 抢红包」是当作连写词放进
  // _incomeCues 的，可中文里几乎不会连写 —— 钱数总插在动词和「红包」之间：
  // 「领了 15 块钱红包」。三个连写词一个都不命中，两张方向词表也都是 0，
  // 计数平手后按缺省落成支出：收进 15 块被记成花掉 15 块。
  //
  // 这里守一件事：动词 + 量词/金额 + 红包 = 收进来；同时反向的「发红包」
  // 一条都不能被这条新规则翻成收入。
  group('V48 · 收红包', () {
    test('「我今天领了15块钱红包」是收入', () {
      final ParsedIntent intent = parser().parse('我今天领了15块钱红包');
      expect(intent.type, AssistantIntentType.recordTransaction);
      expect(intent.amountCents, 1500);
      expect(intent.isExpense, isFalse);
    });

    test('「抢到8块红包」「收了个200的红包」都是收入', () {
      expect(parser().parse('抢到8块红包').isExpense, isFalse);
      expect(parser().parse('收了个200的红包').isExpense, isFalse);
      expect(parser().parse('群里领了个红包 66').isExpense, isFalse);
    });

    test('红包落进收入分类，不会被支出分类抢走', () {
      final ParsedIntent intent = parser().parse('我今天领了15块钱红包');
      expect(intent.categoryId, 'c-more-in');
    });

    test('「发红包」这条新规则一条都翻不走', () {
      // 动词集合里刻意不放「发」「送」——给出去的钱由 _expenseCues 的
      // 「发红包」与 _giveOut 的「给 + 谁 + 发」两处兜住。
      expect(parser().parse('发红包 200').isExpense, isTrue);
      expect(parser().parse('给朋友发了200块钱红包').isExpense, isTrue);
      expect(parser().parse('我发了88块红包给同事').isExpense, isTrue);
    });
  });

  // V52：「给我二十块钱」这种没有动词的口语。
  //
  // V47 的四条句式都要求一个双向动词（转/发/还/送…）或者「给我」后面
  // 紧跟动词。可真到嘴边的说法是「我朋友给我20块钱现金，给我的」——
  // 动词一个没有，「给我」后面直接是钱。四条句式全落空，两张方向词表
  // 也都是 0，计数平手后按缺省落成支出：收进来的 20 被记成花掉 20。
  //
  // 这里守一件事：钱跟着「给我」走就是收入；钱跟着「我给 / 给谁」走
  // 仍然是支出。
  group('V52 · 给我钱', () {
    test('「我朋友给我20块钱现金，给我的」是收入', () {
      final ParsedIntent intent = parser().parse('我朋友给我20块钱现金，给我的');
      expect(intent.type, AssistantIntentType.recordTransaction);
      expect(intent.amountCents, 2000);
      expect(intent.isExpense, isFalse);
    });

    test('「给我」的几种说法都算收入', () {
      for (final String text in <String>[
        '朋友给我转了20',
        '给我二十块钱',
        '我妈给了我五百块现金',
      ]) {
        expect(parser().parse(text).isExpense, isFalse, reason: text);
      }
    });

    test('反过来「我给谁钱」还是支出', () {
      for (final String text in <String>[
        '我给朋友20块钱',
        '给同事带了杯咖啡 18',
        '给孩子买奶粉 200',
      ]) {
        expect(parser().parse(text).isExpense, isTrue, reason: text);
      }
    });
  });
}

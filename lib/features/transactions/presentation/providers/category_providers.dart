import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../../../../app/providers.dart';
import '../../data/category_dao.dart';
import '../../data/models/category_model.dart';

/// 全部分类。
///
/// 分类是低频变更数据（用户偶尔加一个），一次全表查询几十行，
/// 为它做缓存反而要写失效逻辑；用 [ledgerRevisionProvider] 兜住
/// 「刚新建了分类」这一种场景就够。
class CategoryListNotifier extends AsyncNotifier<List<CategoryModel>> {
  @override
  Future<List<CategoryModel>> build() async {
    ref.watch(ledgerRevisionProvider);
    return ref.watch(categoryDaoProvider).getAll();
  }

  /// 新建分类后同时 bump revision，让账本列表也跟着刷新。
  Future<void> addCategory(CategoryModel category) async {
    // writeLog 默认是 false（批量补分类不该刷屏），用户手动新建要留痕。
    await ref.read(categoryDaoProvider).insert(category, writeLog: true);
    _refresh();
  }

  /// 改名 / 换图标 / 换收支属性。
  Future<void> updateCategory(CategoryModel category) async {
    await ref.read(categoryDaoProvider).update(category, writeLog: true);
    _refresh();
  }

  /// 归档 / 取消归档。
  ///
  /// 归档只影响记账页下拉里的可见性，历史流水照旧能显示它的名字和图标 ——
  /// 这就是它和删除的区别，也是它存在的原因。
  Future<void> setArchived(String id, bool archived) async {
    final CategoryModel? current =
        state.valueOrNull?.where((CategoryModel c) => c.id == id).firstOrNull;
    if (current == null) return;
    // 走 setArchived 而不是 update(copyWith)：update 的字段 diff 里
    // 刻意不含 is_archived（归档有自己的一句话），从这里走才留得下日志。
    await ref
        .read(categoryDaoProvider)
        .setArchived(id, archived, writeLog: true);
    _refresh();
  }

  /// 删除分类。
  ///
  /// 只在「没有任何流水引用它」时允许：否则外键会拒绝，
  /// 而强行级联删除等于替用户抹掉历史。被引用时抛 [CategoryInUseException]。
  Future<void> deleteCategory(String id) async {
    try {
      await ref.read(categoryDaoProvider).delete(id, writeLog: true);
    } on DatabaseException catch (error) {
      throw CategoryInUseException(id, error);
    }
    _refresh();
  }

  void _refresh() {
    ref.read(ledgerRevisionProvider.notifier).bump();
    ref.invalidateSelf();
  }
}

/// 分类被流水引用、无法删除。
class CategoryInUseException implements Exception {
  CategoryInUseException(this.categoryId, this.cause);

  final String categoryId;
  final Object cause;

  @override
  String toString() => '这个分类下还有流水，先归档或改掉那些流水的分类。';
}

final categoryListNotifierProvider =
    AsyncNotifierProvider<CategoryListNotifier, List<CategoryModel>>(
  CategoryListNotifier.new,
);

/// 某个自然月里各分类的用量：笔数与金额。分类管理页在每格下面写「23 笔 · 18%」。
///
/// 【为什么是「一个月」而不是「全部历史」】管理页要回答的问题是
/// 「哪个分类该合并、哪个该归档」。全部历史的数字只增不减，
/// 三年前用过的分类永远排在第一；单月用量才反映「现在怎么花」。
///
/// 【V22 L14：为什么从固定当月改成 family】改之前口径写死在
/// `DateTime.now()`，用户看着「本月未用」想让某个分类退役时，
/// 判断依据只有这一个月 —— 春节那个月没用的「年货」分类，
/// 三月看还是「本月未用」，其实上个月用了十几次。把月份做成参数以后，
/// 管理页自己带一个步进器，往前翻着看再决定归不归档。
///
/// 参数是「那个月 1 日零点」的 DateTime（[monthStartOf] 归一化）：
/// 用 DateTime 当 family key 而不是 '2026-11' 字符串，是为了让
/// 调用方没法拼出一个不存在的月份；`==` 对 DateTime 是按微秒比，
/// 同一个月必须传同一个 1 日零点，否则会多查一次。
///
/// 一次 GROUP BY 拿全部，不按格逐次查（见 [CategoryDao.usageByCategory]）。
final categoryUsageProvider =
    FutureProvider.family<Map<String, CategoryUsage>, DateTime>(
        (Ref ref, DateTime month) async {
  ref.watch(ledgerRevisionProvider);
  final DateTime start = monthStartOf(month);
  return ref.watch(categoryDaoProvider).usageByCategory(
        startMs: start.millisecondsSinceEpoch,
        endMs: DateTime(start.year, start.month + 1).millisecondsSinceEpoch,
      );
});

/// 把一个 DateTime 归一到「它所在那个月的 1 日零点」。
///
/// family 的参数必须稳定：同一时刻传进来两次，只要有一个是月中，
/// 就会变成两个 key、两次查询，而结果完全一样。
DateTime monthStartOf(DateTime value) => DateTime(value.year, value.month);

/// 用量口径的月份（V22 L14）。默认当月，只允许往回翻。
///
/// 【为什么不能翻到未来】未来那个月一条流水都没有，翻过去整页都是
/// 「未用」，看起来像分类丢了。上限就是当月。
class CategoryUsageMonth extends Notifier<DateTime> {
  @override
  DateTime build() => monthStartOf(DateTime.now());

  void setMonth(DateTime month) => state = _clamp(month);

  void shift(int delta) =>
      state = _clamp(DateTime(state.year, state.month + delta));

  void resetToToday() => state = monthStartOf(DateTime.now());

  static DateTime _clamp(DateTime month) {
    final DateTime normal = monthStartOf(month);
    final DateTime current = monthStartOf(DateTime.now());
    if (normal.isAfter(current)) return current;
    // 下界与复盘页同一条：1970 年 1 月，再往前翻是没记过账的年代。
    final DateTime floor = DateTime(1970);
    if (normal.isBefore(floor)) return floor;
    return normal;
  }
}

final categoryUsageMonthProvider =
    NotifierProvider<CategoryUsageMonth, DateTime>(CategoryUsageMonth.new);

/// 按收支类型切片的分类列表（**只含未归档**）。
///
/// 做成 family 而不是让每个 UI 自己 `where(...)`：
/// 记账页同屏存在「支出」「收入」两档，切档不该重新查库；
/// 过滤与排序规则也只写这一处，避免某个页面忘了按 sort_order 排。
///
/// 归档过滤放在这里而不是各页面：只要走这个 Provider 就一定看不到归档项，
/// 不存在「某个入口忘了过滤」的可能。
final categoriesOfTypeProvider =
    Provider.family<AsyncValue<List<CategoryModel>>, CategoryType>(
  (ref, CategoryType type) => ref.watch(categoryListNotifierProvider).whenData(
        (List<CategoryModel> all) => all
            .where((CategoryModel c) => c.type == type && !c.isArchived)
            .toList(growable: false),
      ),
);

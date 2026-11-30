import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/config/app_theme.dart';
import '../../../shared/utils/app_page_route.dart';
import '../../../shared/utils/category_tint.dart';
import '../../../shared/utils/motion.dart';
import '../../../shared/widgets/app_toast.dart';
import '../../../shared/widgets/empty_state_widget.dart';
import '../../../shared/widgets/icon_picker_sheet.dart';
import '../../../shared/widgets/ledger_app_bar.dart';
import '../../../shared/widgets/ledger_icons.dart';
import '../../../shared/widgets/month_stepper.dart';
import '../../transactions/data/category_dao.dart';
import '../../transactions/data/models/category_model.dart';
import '../../transactions/presentation/providers/category_providers.dart';

/// 分类管理（指令 21）。
///
/// 【为什么需要这一页】记账页的分类网格是「选择器」，不是「编辑器」：
/// 它只铺出还没归档的分类，改不了名字、换不了图标、删不掉多余项。
/// 用户用满两个月后必然出现「餐饮 / 吃饭 / 外卖」三个意思一样的分类，
/// 没有这一页，他唯一能做的就是在记账时忍着。
///
/// 【为什么归档排在删除前面】删分类会打断历史流水的外键：翻到三个月前
/// 那笔「餐饮」，分类栏会变成空白 —— 等于替用户改了历史。归档只是把它
/// 从选择器里收起来，老流水照样认得它。所以这一页的默认动作是归档，
/// 删除放在二级菜单里，并且要二次确认。
///
/// 【为什么支出 / 收入分两档而不是混排】两档的分类本来就互不通用
/// （记支出时看不见收入分类），混在一起排用户得先认标签再找名字。
class CategoryManageScreen extends ConsumerStatefulWidget {
  const CategoryManageScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext context) => const CategoryManageScreen(),
      ),
    );
  }

  @override
  ConsumerState<CategoryManageScreen> createState() =>
      _CategoryManageScreenState();
}

class _CategoryManageScreenState extends ConsumerState<CategoryManageScreen> {
  CategoryType _type = CategoryType.expense;

  /// 已归档区是否展开。默认收起：归档是用户主动说「别再让我看见它」，
  /// 默认摊开等于把他的决定又推回脸上。
  bool _showArchived = false;

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<CategoryModel>> async =
        ref.watch(categoryListNotifierProvider);

    return Scaffold(
      key: const ValueKey<String>('category-manage-screen'),
      appBar: const LedgerAppBar(title: '分类管理', subtitle: '分类是记账的分类轴，删之前先归档'),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey<String>('category-manage-add'),
        onPressed: _openCreateDialog,
        icon: const Icon(Icons.add_rounded, size: 20),
        label: const Text('新建分类'),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: <Widget>[
            _TypeSwitch(
              value: _type,
              onChanged: (CategoryType next) => setState(() {
                _type = next;
                // 换档时把归档区收回去：收入和支出的归档不是一回事。
                _showArchived = false;
              }),
            ),
            const _UsageMonthBar(),
            Expanded(
              child: async.when(
                loading: () => const Center(
                  key: ValueKey<String>('category-manage-loading'),
                  child: CircularProgressIndicator(),
                ),
                error: (Object error, StackTrace _) => Center(
                  key: const ValueKey<String>('category-manage-error'),
                  child: Text('分类读取失败：$error'),
                ),
                data: _buildBody,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(List<CategoryModel> all) {
    final List<CategoryModel> ofType =
        all.where((CategoryModel c) => c.type == _type).toList(growable: false);
    // 用量没到（首帧）时给一个空 map：格子先按「0 笔」画出来，数字到了再
    // 就地换掉。比整页 loading 好 —— 用户打开这一页是想看分类长什么样，
    // 不是为了看笔数。
    final DateTime usageMonth = ref.watch(categoryUsageMonthProvider);
    final Map<String, CategoryUsage> usage =
        ref.watch(categoryUsageProvider(usageMonth)).valueOrNull ??
            const <String, CategoryUsage>{};
    // 用量口径是本月的当下（不是钱包里那个「本月」）：用户可能把首页翻到
    // 三月，那是「看账」，而这里问的是「这个分类最近还在用吗」。
    final DateTime thisMonth = monthStartOf(DateTime.now());
    final bool atCurrentMonth = usageMonth == thisMonth;
    // 占比的分母取「这一档所有分类的金额之和」而不是「这一档全部流水」。
    // 后者含未分类流水，会让所有分类的百分比加起来不到 100，用户会以为
    // 少算了一个分类。
    final int typeTotal = ofType.fold<int>(
      0,
      (int sum, CategoryModel c) => sum + (usage[c.id]?.amountCents ?? 0),
    );
    final List<CategoryModel> active = ofType
        .where((CategoryModel c) => !c.isArchived)
        .toList(growable: false);
    final List<CategoryModel> archived =
        ofType.where((CategoryModel c) => c.isArchived).toList(growable: false);

    if (ofType.isEmpty) {
      return EmptyStateWidget(
        key: const ValueKey<String>('category-manage-empty'),
        icon: Icons.category_outlined,
        title: '这一档还没有分类',
        hint:
            _type == CategoryType.expense ? '新建一个，记账时直接选它。' : '工资、副业、报销，三五个够用。',
      );
    }

    return ListView(
      key: const ValueKey<String>('category-manage-body'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      children: <Widget>[
        if (active.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
            child: Text(
              '这一档的分类都归档了，展开下面的「已归档」可以恢复。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          )
        else
          _CategoryGrid(
            categories: active,
            usage: usage,
            typeTotalCents: typeTotal,
            isCurrentMonth: atCurrentMonth,
            onTap: _openEditDialog,
            onLongPress: _openActions,
          ),
        if (archived.isNotEmpty) ...<Widget>[
          _ArchivedHeader(
            count: archived.length,
            expanded: _showArchived,
            onToggle: () => setState(() => _showArchived = !_showArchived),
          ),
          if (_showArchived)
            // 半透明：一眼能看出这些格子是「收起来的」，不是普通分类。
            Opacity(
              opacity: 0.62,
              child: _CategoryGrid(
                categories: archived,
                usage: usage,
                typeTotalCents: typeTotal,
                isCurrentMonth: atCurrentMonth,
                onTap: _openEditDialog,
                onLongPress: _openActions,
              ),
            ),
        ],
      ],
    );
  }

  Future<void> _openCreateDialog() async {
    final CategoryModel? created = await CategoryEditDialog.show(
      context,
      type: _type,
      suggestSortOrder: _nextSortOrder(),
    );
    if (created == null || !mounted) return;
    await ref.read(categoryListNotifierProvider.notifier).addCategory(created);
    if (!mounted) return;
    AppToast.success(context, '已添加「${created.name}」');
  }

  Future<void> _openEditDialog(CategoryModel category) async {
    final CategoryModel? edited = await CategoryEditDialog.show(
      context,
      type: category.type,
      existing: category,
    );
    if (edited == null || !mounted) return;
    await ref
        .read(categoryListNotifierProvider.notifier)
        .updateCategory(edited);
    if (!mounted) return;
    AppToast.success(context, '已更新「${edited.name}」');
  }

  int _nextSortOrder() {
    final List<CategoryModel>? all =
        ref.read(categoryListNotifierProvider).valueOrNull;
    if (all == null) return 0;
    int max = -1;
    for (final CategoryModel c in all) {
      if (c.type == _type && c.sortOrder > max) max = c.sortOrder;
    }
    return max + 1;
  }

  Future<void> _setArchived(CategoryModel category, bool archived) async {
    await ref
        .read(categoryListNotifierProvider.notifier)
        .setArchived(category.id, archived);
    if (!mounted) return;
    AppToast.info(
      context,
      archived ? '已归档「${category.name}」' : '已恢复「${category.name}」',
    );
  }

  /// 长按弹出的底部操作层。
  ///
  /// 为什么是长按而不是每格一个「···」：4 列网格里每格只有 66~84 逻辑像素宽，
  /// 塞一个 24px 的菜单按钮，图标本身就要缩到 40 以下，扫视效率反而下降。
  /// 点按 = 最常用（改名换图标），长按 = 其余全部。
  Future<void> _openActions(CategoryModel category) async {
    final bool archived = category.isArchived;
    final String? action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext sheetContext) {
        final ColorScheme scheme = Theme.of(sheetContext).colorScheme;
        final TextTheme text = Theme.of(sheetContext).textTheme;
        return SafeArea(
          child: Column(
            key: const ValueKey<String>('category-actions-sheet'),
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(
                  children: <Widget>[
                    Text(
                      category.name,
                      style: text.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (archived) ...<Widget>[
                      const SizedBox(width: 8),
                      Text(
                        '已归档',
                        style: text.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              ListTile(
                key: const ValueKey<String>('category-action-edit'),
                leading: const Icon(Icons.edit_outlined),
                title: const Text('改名 / 换图标'),
                onTap: () => Navigator.of(sheetContext).pop('edit'),
              ),
              ListTile(
                key: const ValueKey<String>('category-action-archive'),
                leading: Icon(
                  archived ? Icons.unarchive_outlined : Icons.archive_outlined,
                ),
                title: Text(archived ? '恢复使用' : '归档'),
                subtitle: Text(
                  archived ? '重新出现在记账页的分类里' : '记账时不再出现，历史流水照样认得它',
                  style: text.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                onTap: () => Navigator.of(sheetContext).pop('archive'),
              ),
              ListTile(
                key: const ValueKey<String>('category-action-delete'),
                leading: Icon(Icons.delete_outline, color: scheme.error),
                title: Text('删除', style: TextStyle(color: scheme.error)),
                onTap: () => Navigator.of(sheetContext).pop('delete'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (action == null || !mounted) return;
    if (action == 'edit') {
      await _openEditDialog(category);
    } else if (action == 'archive') {
      await _setArchived(category, !archived);
    } else if (action == 'delete') {
      await _confirmDelete(category);
    }
  }

  Future<void> _confirmDelete(CategoryModel category) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        key: const ValueKey<String>('category-delete-dialog'),
        title: Text('删除「${category.name}」？'),
        content: const Text(
          '已经用过这个分类的流水会失去分类标签，金额和账户不受影响。'
          '如果只是不想在记账时看见它，归档更安全。',
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('category-delete-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey<String>('category-delete-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    try {
      await ref
          .read(categoryListNotifierProvider.notifier)
          .deleteCategory(category.id);
      if (!mounted) return;
      AppToast.success(context, '已删除「${category.name}」');
    } on CategoryInUseException catch (error) {
      if (!mounted) return;
      AppToast.error(context, error.toString());
    }
  }
}

/// 用量口径的月份条（V22 L14）。
///
/// 【为什么放在类型切换下面而不是夹在标题里】分类管理页的标题是
/// 「分类管理 / 分类是记账的分类轴」，标题右边已经有返回和空白，
/// 再塞一个月份步进器会把副标题挤成省略号；而这一条只影响格子下面
/// 那行「23 笔 · 18%」，紧挨着格子才是它该在的位置。
///
/// 【为什么默认当月且只能往回翻】用户来这一页是为了决定「归档还是留」，
/// 未来那个月必然是空的，翻过去整页「未使用」像是分类丢了。
class _UsageMonthBar extends ConsumerWidget {
  const _UsageMonthBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final DateTime month = ref.watch(categoryUsageMonthProvider);
    final DateTime thisMonth = monthStartOf(DateTime.now());
    final bool atCurrent = month == thisMonth;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
      child: Row(
        children: <Widget>[
          Flexible(
            child: Text(
              atCurrent ? '这些分类最近还在用吗' : '往前翻着看用量',
              key: const ValueKey<String>('category-usage-month-hint'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 8),
          // 固定宽度：MonthStepper 内部是 Row(min) + Flexible 文字，
          // 直接塞进外层 Row 会拿到无界宽度，Flexible 当场报错。
          SizedBox(
            width: 158,
            child: MonthStepper(
              label:
                  month.year.toString() + ' 年 ' + month.month.toString() + ' 月',
              prevKey: const ValueKey<String>('category-usage-month-prev'),
              labelKey: const ValueKey<String>('category-usage-month-label'),
              nextKey: const ValueKey<String>('category-usage-month-next'),
              onPrev: () =>
                  ref.read(categoryUsageMonthProvider.notifier).shift(-1),
              onNext: () =>
                  ref.read(categoryUsageMonthProvider.notifier).shift(1),
              // 只有翻过以后才让点标签回来：已经当月了再点没有任何变化，
              // 可点的外观反而是个谎。
              onLabelTap: atCurrent
                  ? null
                  : () => ref
                      .read(categoryUsageMonthProvider.notifier)
                      .resetToToday(),
              labelTooltip: '回到本月',
              nextEnabled: !atCurrent,
              prevSemanticLabel: '上一个月',
              nextSemanticLabel: '下一个月',
            ),
          ),
        ],
      ),
    );
  }
}

/// 支出 / 收入 两档切换。
///
/// 与记账页的三档条同款视觉，但只有两档：分类只分收支，
/// 转账没有分类这个概念。
class _TypeSwitch extends StatelessWidget {
  const _TypeSwitch({required this.value, required this.onChanged});

  final CategoryType value;
  final ValueChanged<CategoryType> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: _button(
              context,
              type: CategoryType.expense,
              label: '支出',
              icon: Icons.arrow_upward_rounded,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _button(
              context,
              type: CategoryType.income,
              label: '收入',
              icon: Icons.arrow_downward_rounded,
            ),
          ),
        ],
      ),
    );
  }

  Widget _button(
    BuildContext context, {
    required CategoryType type,
    required String label,
    required IconData icon,
  }) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool selected = type == value;

    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        key: ValueKey<String>('category-manage-tab-${type.value}'),
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        onTap: () => onChanged(type),
        child: AnimatedContainer(
          duration: motionDuration(context, AppTheme.motionFast),
          height: 42,
          decoration: BoxDecoration(
            color: selected
                ? scheme.primary.withValues(alpha: 0.14)
                : scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(AppTheme.radiusCard),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(
                icon,
                size: 16,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: selected ? scheme.primary : scheme.onSurface,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 分类网格：4 列，圆形图标 + 下方名字。
///
/// 【为什么和记账页同款】这两处是同一批数据、同一套心智模型：用户在记账页
/// 记住「咖啡杯 = 咖啡」，到了管理页却看见一行一行的列表，就得重新认一遍。
/// 同款格子还顺带解决了另一个问题 —— 管理页的格子和记账页一样能一眼扫完，
/// 用户不必滚动就能判断「我到底有多少分类、哪几个是重复的」。
///
/// 【为什么是 4 列不是 5 列】记账页 5 列是因为它要在一屏里塞下尽量多的选项；
/// 管理页要留长按区域、还要在 320 窄屏上让名字不被截断，4 列更稳。
class _CategoryGrid extends StatelessWidget {
  const _CategoryGrid({
    required this.categories,
    required this.usage,
    required this.typeTotalCents,
    required this.onTap,
    required this.onLongPress,
    this.isCurrentMonth = true,
  });

  final List<CategoryModel> categories;

  /// 分类 id -> 本月笔数与金额。
  final Map<String, CategoryUsage> usage;

  /// 这一档分类的金额合计，占比的分母。
  final int typeTotalCents;
  final ValueChanged<CategoryModel> onTap;
  final ValueChanged<CategoryModel> onLongPress;

  /// 正在看的这个月是不是当月（V22 L14）。
  ///
  /// 只影响空用量的说法：当月空着写「本月未用」，往前翻着看时写
  /// 「当月未用」会让人以为说的是现在这个月，所以退成中性的「未使用」。
  final bool isCurrentMonth;

  static const int _columns = 4;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          const double spacing = 8;
          final double usable = constraints.maxWidth - spacing * (_columns - 1);
          final double cellWidth = usable / _columns;
          // 图标直径跟着格子走：320 屏约 62，390 屏约 79，都落在拇指能点的范围。
          final double circle = (cellWidth * 0.82).clamp(48.0, 72.0);

          return Wrap(
            spacing: spacing,
            runSpacing: 14,
            children: <Widget>[
              for (final CategoryModel category in categories)
                SizedBox(
                  width: cellWidth,
                  child: _CategoryTile(
                    key: ValueKey<String>('category-row-${category.id}'),
                    category: category,
                    circle: circle,
                    usage: usage[category.id] ?? CategoryUsage.zero,
                    typeTotalCents: typeTotalCents,
                    isCurrentMonth: isCurrentMonth,
                    onTap: () => onTap(category),
                    onLongPress: () => onLongPress(category),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// 单个分类格。点按编辑，长按弹操作层。
class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    super.key,
    required this.category,
    required this.circle,
    required this.usage,
    required this.typeTotalCents,
    required this.onTap,
    required this.onLongPress,
    this.isCurrentMonth = true,
  });

  final CategoryModel category;
  final double circle;
  final CategoryUsage usage;
  final int typeTotalCents;
  final bool isCurrentMonth;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool archived = category.isArchived;

    return Semantics(
      button: true,
      label: archived ? '${category.name}，已归档' : category.name,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                Container(
                  width: circle,
                  height: circle,
                  // 【V27 / B2】圆底与图标跟着分类色走。
                  //
                  // 以前这里是 surfaceContainerHigh + onSurface：一整屏分类
                  // 全是黑描边压在近白圆底上，和记账页那些彩色分类（餐饮
                  // 绿、交通紫、购物红）是两副面孔。同一类在哪儿都该是同一个
                  // 颜色 —— 这条在 [CategoryTint] 的文档里写着，环图、流水行、
                  // 记账页都遵守，只有这一页漏了。
                  //
                  // 归档项仍退成中性灰：它已经不在选择器里，不该继续占着
                  // 一个颜色身份。
                  decoration: BoxDecoration(
                    color: archived
                        ? scheme.surfaceContainerHigh
                        : CategoryTint.background(context, category.icon),
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: LedgerIcon(
                      category.icon,
                      size: circle * 0.46,
                      color: archived
                          ? scheme.onSurfaceVariant
                          : CategoryTint.foreground(context, category.icon),
                    ),
                  ),
                ),
                if (archived)
                  // 归档标记必须留在格子上：展开归档区以后，用户要能一眼分清
                  // 「这个正在用」和「这个收起来了」，而不是靠透明度猜。
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      key: ValueKey<String>(
                          'category-archived-badge-${category.id}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      // 角标压在分类圆底上，两层底色叠着 —— 深色下再加一圈
                      // 灰边会显出双重轮廓，改成只有浅色有 hairline。
                      decoration: AppTheme.insetDecoration(
                        scheme,
                        radius: 999,
                        darkAlpha: 1,
                      ),
                      child: Text(
                        '已归档',
                        style: text.labelSmall?.copyWith(
                          fontSize: 9,
                          height: 1.2,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              category.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: text.labelMedium?.copyWith(
                color: archived ? scheme.onSurfaceVariant : scheme.onSurface,
                fontWeight: FontWeight.w400,
              ),
            ),
            // 【为什么把用量放在名字下面而不是角标上】角标已经被「已归档」
            // 占了，两个角标叠在一起谁也不清楚自己在标什么。名字下面这一行
            // 是空的，而且它读起来是「名字的注解」，位置本身就是语义。
            // 只有一笔都没记过的分类才写「本月未用」——写「0 笔 · 0%」
            // 像是算错了。
            const SizedBox(height: 2),
            Text(
              _usageLabel(),
              key: ValueKey<String>('category-usage-${category.id}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: text.labelSmall?.copyWith(
                fontSize: 10,
                // 10px 小字走 w500：这一行是「3 笔 · 75%」，w400 在深色底上
                // 笔画会断，读起来像灰雾（V4 方案坑 4）。
                fontWeight: FontWeight.w500,
                height: 1.2,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 「23 笔 · 18%」或「本月未用」/「未使用」。
  String _usageLabel() {
    // 只有当月空着才写「本月未用」；翻到别的月份时说「本月」是错的。
    if (usage.count <= 0) return isCurrentMonth ? '本月未用' : '未使用';
    // 分母为 0 时（全部金额都是 0）占比没有意义，只报笔数。
    // 占比不足 1% 时写「<1%」而不是「0%」：这一格明明有一笔，写 0% 像是
    // 统计漏了它。
    // 判「不足 1%」用乘法而不是四舍五入后的结果：0.6% 四舍五入会变成 1%，
    // 那是把占比说大了。小于 1% 就老实写 <1%。
    String percent = '';
    if (typeTotalCents > 0) {
      final bool under1 = usage.amountCents * 100 < typeTotalCents;
      final int rounded = (usage.amountCents * 100 / typeTotalCents).round();
      percent = ' · ' + (under1 ? '<1' : rounded.toString()) + '%';
    }
    return usage.count.toString() + ' 笔' + percent;
  }
}

/// 已归档区标题：整行可点，用来展开 / 收起。
class _ArchivedHeader extends StatelessWidget {
  const _ArchivedHeader({
    required this.count,
    required this.expanded,
    required this.onToggle,
  });

  final int count;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: InkWell(
        key: const ValueKey<String>('category-archived-header'),
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Row(
            children: <Widget>[
              Icon(
                expanded
                    ? Icons.keyboard_arrow_down_rounded
                    : Icons.keyboard_arrow_right_rounded,
                size: AppTheme.iconSm,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Text(
                '已归档 · $count',
                style: text.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  letterSpacing: 0.4,
                ),
              ),
              const Spacer(),
              Text(
                expanded ? '收起' : '展开',
                style: text.labelSmall?.copyWith(
                  color: scheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 新建 / 编辑分类的弹窗。
///
/// 名字和图标放在同一个弹窗里：分类只有这两个属性值得改，
/// 分成两步只会让「换一个图标」这种小动作变成两次跳转。
class CategoryEditDialog extends StatefulWidget {
  const CategoryEditDialog({
    super.key,
    required this.type,
    this.existing,
    this.suggestSortOrder = 0,
  });

  final CategoryType type;
  final CategoryModel? existing;
  final int suggestSortOrder;

  static Future<CategoryModel?> show(
    BuildContext context, {
    required CategoryType type,
    CategoryModel? existing,
    int suggestSortOrder = 0,
  }) {
    return showDialog<CategoryModel>(
      context: context,
      builder: (BuildContext _) => CategoryEditDialog(
        type: type,
        existing: existing,
        suggestSortOrder: suggestSortOrder,
      ),
    );
  }

  @override
  State<CategoryEditDialog> createState() => _CategoryEditDialogState();
}

class _CategoryEditDialogState extends State<CategoryEditDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.existing?.name ?? '');
  String? _icon;
  String? _error;

  @override
  void initState() {
    super.initState();
    _icon = widget.existing?.icon;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickIcon() async {
    final String? picked = await showIconPickerSheet(
      context,
      selected: _icon,
      title: '分类图标',
    );
    if (picked == null || !mounted) return;
    setState(() => _icon = picked);
  }

  void _submit() {
    final String name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '给分类起个名字');
      return;
    }
    if (name.runes.length > 8) {
      setState(() => _error = '名字最多 8 个字，记账时要能一眼扫完');
      return;
    }

    final CategoryModel? existing = widget.existing;
    if (existing != null) {
      Navigator.of(context).pop(existing.copyWith(name: name, icon: _icon));
      return;
    }

    Navigator.of(context).pop(
      CategoryModel.create(
        name: name,
        type: widget.type,
        icon: _icon,
        sortOrder: widget.suggestSortOrder,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool editing = widget.existing != null;

    return AlertDialog(
      key: const ValueKey<String>('category-edit-dialog'),
      title: Text(editing ? '编辑分类' : '新建分类'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              InkWell(
                key: const ValueKey<String>('category-icon-button'),
                borderRadius: BorderRadius.circular(AppTheme.radiusField),
                onTap: _pickIcon,
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: AppTheme.raisedFill(scheme),
                    borderRadius: BorderRadius.circular(AppTheme.radiusField),
                  ),
                  child: Center(
                    child: LedgerIcon(_icon, size: 24, color: scheme.primary),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  key: const ValueKey<String>('category-name-field'),
                  controller: _name,
                  autofocus: true,
                  maxLength: 8,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (String _) => _submit(),
                  decoration: InputDecoration(
                    hintText: '例如：餐饮',
                    counterText: '',
                    errorText: _error,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '点左边的方块换图标。名字短一点，记账页一屏要放下十个。',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.4,
                ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('category-edit-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('category-edit-save'),
          onPressed: _submit,
          child: Text(editing ? '保存' : '创建'),
        ),
      ],
    );
  }
}

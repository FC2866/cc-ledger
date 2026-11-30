import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/config/app_theme.dart';
import '../../features/transactions/data/models/category_model.dart';
import '../utils/category_tint.dart';
import '../utils/motion.dart';
import 'pressable_scale.dart';
import '../../features/transactions/presentation/providers/category_providers.dart';
import 'ledger_icons.dart';

/// 分类选择器的排列方式。
enum CategorySelectorLayout {
  /// 网格：分类多时换行铺开，一屏看全，不用滑。
  grid,

  /// 单行横滑：记账页底部空间紧张时用，永远只占一行高。
  strip,
}

/// 分类选择器（图标 + 名称）。
///
/// 只负责「画」和「报点」，不认识 Provider —— 分类数据由调用方传入。
/// 这样它既能接 [categoriesOfTypeProvider]，也能在测试里塞三条假数据就跑起来。
///
/// 选中态刻意克制：1.5px 主色描边 + 8% 主色底 + 右上角小勾缩放出现。
/// 不做整块填充、不做投影 —— 记账页一屏有键盘、金额、账户三组焦点，
/// 分类只是「顺手确认一下」，抢眼就变成噪音了。
class CategorySelector extends StatelessWidget {
  const CategorySelector({
    super.key,
    required this.categories,
    required this.onCategorySelected,
    this.selectedId,
    this.layout = CategorySelectorLayout.grid,
    this.columns = 5,
    this.itemSize = 58,
    this.spacing = 8,
    this.runSpacing = 8,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    this.collapsedRows,
    this.onExpand,
  });

  /// 已按类型过滤好的分类列表。
  final List<CategoryModel> categories;

  /// 点击分类的回调。重复点已选中的项也会回调，交给上层决定是否取消。
  final ValueChanged<CategoryModel> onCategorySelected;

  /// 当前选中的分类 id。null 表示未选。
  final String? selectedId;

  final CategorySelectorLayout layout;

  /// 网格模式的列数（只影响格子宽度，不影响换行逻辑）。
  final int columns;

  /// 图标圆形区域的直径。名称字号跟着它缩。
  final double itemSize;

  final double spacing;
  final double runSpacing;
  final EdgeInsetsGeometry padding;

  /// 折叠成几行。null = 不折叠。
  ///
  /// 记账页首屏只给分类两行：分类是「顺手确认」的字段，占掉半屏就等于
  /// 把键盘挤下去，而键盘才是这个页面的主角。超出的部分收进「更多」格。
  final int? collapsedRows;

  /// 点「更多」时的回调。为 null 时不渲染「更多」格。
  final VoidCallback? onExpand;

  @override
  Widget build(BuildContext context) {
    if (categories.isEmpty) {
      return Padding(
        padding: padding,
        child: const _EmptyHint(text: '暂无分类'),
      );
    }

    if (layout == CategorySelectorLayout.strip) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: padding,
        child: Row(
          children: <Widget>[
            for (int i = 0; i < categories.length; i++) ...<Widget>[
              if (i > 0) SizedBox(width: spacing),
              SizedBox(
                width: itemSize + 14,
                child: _CategoryTile(
                  category: categories[i],
                  selected: categories[i].id == selectedId,
                  size: itemSize,
                  onTap: () => onCategorySelected(categories[i]),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return Padding(
      padding: padding,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          // 用 Wrap + 手算宽度，而不是 GridView：
          // GridView 自带滚动，嵌在记账页的滚动视图里会抢手势，
          // 而分类数量本来就不该多到需要滚。
          // 320 窄屏放 5 列时每格只有 48 逻辑像素：图标 46 刚好撑满，
          // 文字区只剩 48 —— 「进货/材料」被截成「进货/...」，「更多 +2」也挤。
          // 按可用宽度降到 4 列，格子宽到 63，四个中文字装得下。
          // 这里按实测宽度判断而不是读 MediaQuery：选择器可能嵌在带内边距的
          // 容器里，屏宽不等于它拿到的那一行的宽度。
          final int effectiveColumns =
              constraints.maxWidth < 340 ? 4 : math.min(columns, 5);
          final double usable =
              constraints.maxWidth - spacing * (effectiveColumns - 1);
          final double cellWidth = usable / effectiveColumns;

          // 折叠：留最后一格给「更多」，正好铺满整数行。
          final int? rows = collapsedRows;
          // 容量按「实际排出来的列数」算，不是按字段里的 columns：
          // 320 屏降到 4 列后若仍按 5 列算，两行的容量是 10，
          // 9 个分类就判定为「装得下」，于是排成 3 行把备注顶下去。
          final bool foldable = rows != null &&
              onExpand != null &&
              categories.length > rows * effectiveColumns;
          final int capacity =
              rows == null ? categories.length : rows * effectiveColumns;
          final List<CategoryModel> visible = foldable
              ? categories.take(capacity - 1).toList(growable: false)
              : (categories.length > capacity
                  ? categories.take(capacity).toList(growable: false)
                  : categories);

          // 【展开动效（B5）】从两行折到三行（或反过来）原先是一帧硬切，
          // 记账页整块内容会「跳」一下。AnimatedSize 让高度在 motionBase 内
          // 长出来，下面的备注、账户跟着平滑下移。
          return AnimatedSize(
            duration: motionDuration(context, AppTheme.motionBase),
            curve: AppTheme.motionCurve,
            alignment: Alignment.topCenter,
            child: Wrap(
              spacing: spacing,
              runSpacing: runSpacing,
              children: <Widget>[
                for (final CategoryModel category in visible)
                  SizedBox(
                    width: cellWidth,
                    child: _CategoryTile(
                      category: category,
                      selected: category.id == selectedId,
                      size: itemSize,
                      onTap: () => onCategorySelected(category),
                    ),
                  ),
                if (foldable)
                  SizedBox(
                    width: cellWidth,
                    child: _MoreTile(
                      size: itemSize,
                      hidden: categories.length - visible.length,
                      onTap: onExpand!,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 单个分类格子。
class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    required this.category,
    required this.selected,
    required this.size,
    required this.onTap,
  });

  final CategoryModel category;
  final bool selected;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    // 【分类色身份（C2）】未选中时用分类自己的色，选中时统一走主色 ——
    // 选中的语义是「就是它」，此时边框、勾、文字已经全是主色，
    // 图标再留着分类色会让选中态看起来没生效。
    final Color tint = CategoryTint.foreground(context, category.icon);
    final Color iconColor = selected ? scheme.primary : tint;

    return PressableScale(
      scale: AppTheme.pressScaleSmall,
      child: GestureDetector(
        key: ValueKey<String>('category-tile-${category.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            AnimatedContainer(
              duration: motionDuration(context, AppTheme.motionFast),
              curve: Curves.easeOut,
              width: size,
              height: size,
              decoration: BoxDecoration(
                // 未选中态不给描边：深色里一圈圈细边会把网格画成表格。
                // 靠「比页面亮一级的圆底」区分就够了（指令 21 的分层原则）。
                color: selected
                    ? scheme.primary.withValues(alpha: 0.16)
                    : CategoryTint.background(context, category.icon),
                shape: BoxShape.circle,
                // 边框宽度参与布局：0 → 1.5 的补间会把里面的图标挤一下。
                // 常驻一条透明边，选中时只换颜色，几何不变。
                border: Border.all(
                  color: selected ? scheme.primary : Colors.transparent,
                  width: 1.5,
                ),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: <Widget>[
                  LedgerIcon(
                    category.icon,
                    size: size * 0.46,
                    color: iconColor,
                    emojiScale: 0.95,
                  ),
                  Positioned(
                    top: 2,
                    right: 2,
                    child: AnimatedScale(
                      duration: motionDuration(context, AppTheme.motionFast),
                      curve: Curves.easeOutBack,
                      scale: selected ? 1 : 0,
                      child: Container(
                        key: ValueKey<String>('category-check-${category.id}'),
                        width: 15,
                        height: 15,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.check,
                          size: 10,
                          color: scheme.onPrimary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              category.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: selected
                        ? scheme.primary
                        : scheme.onSurface.withValues(alpha: 0.78),
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 折叠状态下的「更多」格：胶囊形，和圆格子并排但不抢焦点。
class _MoreTile extends StatelessWidget {
  const _MoreTile({
    required this.size,
    required this.hidden,
    required this.onTap,
  });

  final double size;
  final int hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return PressableScale(
      scale: AppTheme.pressScaleSmall,
      child: GestureDetector(
        key: const ValueKey<String>('category-more'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: AppTheme.insetFill(scheme),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.unfold_more_rounded,
                size: size * 0.42,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '更多 +$hidden',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .labelMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// 分类区里的空态 / 错误提示。
///
/// 【为什么升级成「图标 + 主文案」】原先是一行 bodySmall 灰字居中，在记账页
/// 那种满屏图标和胶囊之间，它读起来像一句被漏掉的调试信息 —— 用户看不出
/// 「这里本来是放东西的」。加一个小圆底图标，位置感就回来了：这是一块空着
/// 的槽，不是一段注释。
class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.text, this.icon = Icons.category_outlined});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: AppTheme.iconSm,
                color: scheme.primary.withValues(alpha: 0.8),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 接 Provider 的分类选择器。
///
/// 切档（支出/收入）时只换 [type]，内部走 [categoriesOfTypeProvider]，
/// 两档的分类已经在内存里切好片，不会重新查库。
class CategorySelectorBound extends ConsumerWidget {
  const CategorySelectorBound({
    super.key,
    required this.type,
    required this.onCategorySelected,
    this.selectedId,
    this.layout = CategorySelectorLayout.grid,
    this.columns = 5,
    this.itemSize = 58,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    this.collapsedRows,
    this.onExpand,
  });

  final CategoryType type;
  final ValueChanged<CategoryModel> onCategorySelected;
  final String? selectedId;
  final CategorySelectorLayout layout;
  final int columns;
  final double itemSize;
  final EdgeInsetsGeometry padding;
  final int? collapsedRows;
  final VoidCallback? onExpand;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<CategoryModel>> async =
        ref.watch(categoriesOfTypeProvider(type));

    return async.when(
      data: (List<CategoryModel> list) => CategorySelector(
        categories: list,
        selectedId: selectedId,
        onCategorySelected: onCategorySelected,
        layout: layout,
        columns: columns,
        itemSize: itemSize,
        padding: padding,
        collapsedRows: collapsedRows,
        onExpand: onExpand,
      ),
      loading: () => Padding(
        padding: padding,
        child: const SizedBox(
          height: 74,
          child: Center(
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      ),
      error: (Object error, StackTrace stack) => Padding(
        padding: padding,
        child: _EmptyHint(
          text: '分类加载失败：${error.toString()}',
          // 失败态换一个图标：这里不是「空着」，是「没读到」，
          // 同一个分类图标会让人以为分类真的一个都没有。
          icon: Icons.error_outline_rounded,
        ),
      ),
    );
  }
}

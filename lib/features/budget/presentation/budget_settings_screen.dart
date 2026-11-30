import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/config/app_theme.dart';
import '../../../app/providers.dart';
import '../../../core/money.dart';
import '../../../shared/utils/app_page_route.dart';
import '../../../shared/widgets/ledger_app_bar.dart';
import '../../../shared/widgets/money_text.dart';
import '../../dashboard/presentation/providers/dashboard_providers.dart';
import '../../transactions/data/models/category_model.dart';
import '../data/budget_dao.dart';
import '../data/models/budget_models.dart';
import '../domain/budget_status.dart';
import 'providers/budget_providers.dart';

/// 预算设置页：本月总额度 + 按分类的额度。
///
/// 【为什么只有一个月的预算】不做「一次设好每月自动生效」的滚动规则。
/// 月度预算的数值本来就该跟着收入变化，自动延续的结果是三月设的
/// 三千块到十二月还在生效，而用户早就忘了。这里改的是「这个月」，
/// 顶上明确写着月份，翻月之后回到未设置 —— 这是刻意的摩擦。
class BudgetSettingsScreen extends ConsumerWidget {
  const BudgetSettingsScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(builder: (_) => const BudgetSettingsScreen()),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final DateTime month = ref.watch(dashboardMonthProvider);
    final String monthKey = BudgetMonthModel.monthKeyOf(month);
    final AsyncValue<BudgetSnapshot> async = ref.watch(budgetSnapshotProvider);

    return Scaffold(
      key: const ValueKey<String>('budget-settings-screen'),
      appBar: const LedgerAppBar(title: '预算', subtitle: '月度总预算与分类上限'),
      body: async.when(
        loading: () => const Center(
          key: ValueKey<String>('budget-settings-loading'),
          child: CircularProgressIndicator(),
        ),
        error: (Object error, StackTrace _) => Center(
          key: const ValueKey<String>('budget-settings-error'),
          child: Text('读不到预算：$error'),
        ),
        data: (BudgetSnapshot snapshot) => ListView(
          key: const ValueKey<String>('budget-settings-body'),
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 32),
          children: <Widget>[
            _MonthHeader(monthKey: monthKey),
            const Divider(height: 32),
            const _SectionHeader(
              title: '月度总预算',
              subtitle: '这个月打算最多花多少',
            ),
            _TotalLimitRow(monthKey: monthKey, snapshot: snapshot),
            const Divider(height: 32),
            _SectionHeader(
              title: '分类预算',
              subtitle: snapshot.hasCategoryBudgets
                  ? '给容易超的那几类单独划一条线'
                  : '还没设。分类预算不影响总额度，只是把总额度拆开看',
            ),
            _CategoryBudgetList(monthKey: monthKey, snapshot: snapshot),
            const SizedBox(height: 8),
            _AddCategoryBudgetButton(monthKey: monthKey, snapshot: snapshot),
            const SizedBox(height: 22),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                '预算只算支出。转账、收入不计入；个人视角下副业的账也不算。',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({required this.monthKey});

  final String monthKey;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final DateTime parsed = BudgetMonthModel.parseMonthKey(monthKey);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Row(
        children: <Widget>[
          Icon(Icons.event_note_outlined,
              size: AppTheme.iconMd, color: scheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Text(
            '${parsed.year} 年 ${parsed.month} 月',
            key: const ValueKey<String>('budget-settings-month'),
            style: theme.textTheme.titleSmall?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '在首页翻月份可切',
            style: theme.textTheme.labelSmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _TotalLimitRow extends ConsumerWidget {
  const _TotalLimitRow({required this.monthKey, required this.snapshot});

  final String monthKey;
  final BudgetSnapshot snapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final BudgetHealth health = snapshot.health;
    final Color tone = _healthColor(scheme, health);

    return InkWell(
      key: const ValueKey<String>('budget-total-row'),
      onTap: () => _editLimit(
        context,
        ref,
        title: '这个月最多花多少',
        initialCents: snapshot.limitCents,
        monthKey: monthKey,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      MoneyText(
                        snapshot.limitCents,
                        key: const ValueKey<String>('budget-total-value'),
                        textKey: const ValueKey<String>('budget-total-text'),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: snapshot.limitCents > 0
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.edit_outlined,
                          size: AppTheme.iconXs,
                          color: scheme.onSurfaceVariant),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    snapshot.limitCents > 0
                        ? '已花 ￥${Money.formatCents(snapshot.spentCents)}'
                        : '还没设，点这里写个数',
                    key: const ValueKey<String>('budget-total-hint'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: snapshot.limitCents > 0
                          ? tone
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (snapshot.limitCents > 0)
              Text(
                health.isOver
                    ? '超 ￥${Money.formatCents(snapshot.remainingCents.abs())}'
                    : '剩 ￥${Money.formatCents(snapshot.remainingCents)}',
                key: const ValueKey<String>('budget-total-remaining'),
                style: theme.textTheme.titleSmall?.copyWith(
                  color: tone,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures()
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CategoryBudgetList extends ConsumerWidget {
  const _CategoryBudgetList({required this.monthKey, required this.snapshot});

  final String monthKey;
  final BudgetSnapshot snapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!snapshot.hasCategoryBudgets) {
      return const SizedBox.shrink();
    }
    final Map<String, CategoryModel> categories =
        ref.watch(categoryMapProvider);
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    final List<String> ids = snapshot.categoryLimits.keys.toList()
      ..sort((String a, String b) {
        final int la = snapshot.categoryLimits[a] ?? 0;
        final int lb = snapshot.categoryLimits[b] ?? 0;
        return lb.compareTo(la);
      });

    return Column(
      key: const ValueKey<String>('budget-category-list'),
      children: <Widget>[
        for (final String id in ids)
          _CategoryBudgetRow(
            key: ValueKey<String>('budget-cat-$id'),
            monthKey: monthKey,
            categoryId: id,
            name: categories[id]?.name ?? '已删除的分类',
            limitCents: snapshot.categoryLimits[id] ?? 0,
            spentCents: snapshot.categorySpent[id] ?? 0,
            theme: theme,
            scheme: scheme,
          ),
      ],
    );
  }
}

class _CategoryBudgetRow extends ConsumerWidget {
  const _CategoryBudgetRow({
    super.key,
    required this.monthKey,
    required this.categoryId,
    required this.name,
    required this.limitCents,
    required this.spentCents,
    required this.theme,
    required this.scheme,
  });

  final String monthKey;
  final String categoryId;
  final String name;
  final int limitCents;
  final int spentCents;
  final ThemeData theme;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final BudgetHealth health =
        BudgetHealth.of(limitCents: limitCents, spentCents: spentCents);
    final Color tone = _healthColor(scheme, health);
    return InkWell(
      onTap: () => _editLimit(
        context,
        ref,
        title: '给「$name」定个上限',
        initialCents: limitCents,
        monthKey: monthKey,
        categoryId: categoryId,
      ),
      onLongPress: () => _removeCategoryBudget(context, ref, name, categoryId),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 9, 20, 9),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    name,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '已花 ￥${Money.formatCents(spentCents)} / ￥${Money.formatCents(limitCents)}',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Text(
              health.isOver
                  ? '超 ￥${Money.formatCents(spentCents - limitCents)}'
                  : '剩 ￥${Money.formatCents(limitCents - spentCents)}',
              key: ValueKey<String>('budget-cat-remaining-$categoryId'),
              style: theme.textTheme.labelMedium?.copyWith(
                color: tone,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded,
                size: AppTheme.iconSm,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.5)),
          ],
        ),
      ),
    );
  }
}

class _AddCategoryBudgetButton extends ConsumerWidget {
  const _AddCategoryBudgetButton(
      {required this.monthKey, required this.snapshot});

  final String monthKey;
  final BudgetSnapshot snapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: TextButton.icon(
        key: const ValueKey<String>('budget-add-category'),
        onPressed: () => _pickCategory(context, ref, monthKey, snapshot),
        icon: const Icon(Icons.add_rounded, size: AppTheme.iconSm),
        label: const Text('加一个分类预算'),
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        ),
      ),
    );
  }
}

Color _healthColor(ColorScheme scheme, BudgetHealth health) {
  switch (health) {
    case BudgetHealth.over:
      return scheme.error;
    case BudgetHealth.warning:
      return const Color(0xFFE0A030);
    case BudgetHealth.healthy:
    case BudgetHealth.unset:
      return scheme.onSurfaceVariant;
  }
}

Future<void> _editLimit(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  required int initialCents,
  required String monthKey,
  String? categoryId,
}) async {
  final int? cents = await showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext _) =>
        _LimitSheet(title: title, initialCents: initialCents),
  );
  if (cents == null || !context.mounted) return;
  final BudgetDao dao = ref.read(budgetDaoProvider);
  if (categoryId == null) {
    await dao.setMonthLimit(month: monthKey, limitCents: cents);
  } else {
    await dao.setCategoryBudget(
      month: monthKey,
      categoryId: categoryId,
      limitCents: cents,
    );
  }
  ref.invalidate(budgetSnapshotProvider);
}

Future<void> _removeCategoryBudget(
  BuildContext context,
  WidgetRef ref,
  String name,
  String categoryId,
) async {
  final DateTime month = ref.read(dashboardMonthProvider);
  final String monthKey = BudgetMonthModel.monthKeyOf(month);
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      key: const ValueKey<String>('budget-remove-dialog'),
      title: Text('撤掉「$name」的预算？'),
      content: const Text('只删这条上限，不影响任何流水。'),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('budget-remove-cancel'),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('算了'),
        ),
        TextButton(
          key: const ValueKey<String>('budget-remove-ok'),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('撤掉'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  await ref
      .read(budgetDaoProvider)
      .deleteCategoryBudget(month: monthKey, categoryId: categoryId);
  ref.invalidate(budgetSnapshotProvider);
}

Future<void> _pickCategory(
  BuildContext context,
  WidgetRef ref,
  String monthKey,
  BudgetSnapshot snapshot,
) async {
  final List<CategoryModel> all = ref
      .read(categoryMapProvider)
      .values
      .where((CategoryModel c) => c.type == CategoryType.expense)
      .toList()
    ..sort((CategoryModel a, CategoryModel b) =>
        a.sortOrder.compareTo(b.sortOrder));
  final List<CategoryModel> available = all
      .where((CategoryModel c) => !snapshot.categoryLimits.containsKey(c.id))
      .toList();
  if (available.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('所有支出分类都已经有预算了')),
    );
    return;
  }
  final CategoryModel? picked = await showModalBottomSheet<CategoryModel>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext _) => _CategoryPickSheet(categories: available),
  );
  if (picked == null || !context.mounted) return;
  await _editLimit(
    context,
    ref,
    title: '给「${picked.name}」定个上限',
    initialCents: 0,
    monthKey: monthKey,
    categoryId: picked.id,
  );
}

/// 金额输入弹层。全程整数：只收数字和小数点，确认时走 Money.tryParseCents。
class _LimitSheet extends StatefulWidget {
  const _LimitSheet({required this.title, required this.initialCents});

  final String title;
  final int initialCents;

  @override
  State<_LimitSheet> createState() => _LimitSheetState();
}

class _LimitSheetState extends State<_LimitSheet> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialCents > 0 ? Money.formatCents(widget.initialCents) : '',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final int? parsed = Money.tryParseCents(_controller.text);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        key: const ValueKey<String>('budget-limit-sheet'),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        // 【V23 / P4】顶沿一道微拟态高光，与概览卡同一套语言。
        decoration: AppTheme.sheetDecoration(scheme),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              widget.title,
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('budget-limit-field'),
              controller: _controller,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
              ],
              textInputAction: TextInputAction.done,
              style: theme.textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w600),
              decoration: InputDecoration(
                hintText: '0.00',
                prefixText: '¥ ',
                isDense: true,
                filled: true,
                fillColor: AppTheme.insetFill(scheme),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusField),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusField),
                  borderSide: BorderSide(color: scheme.primary, width: 1.5),
                ),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (parsed != null) Navigator.of(context).pop(parsed);
              },
            ),
            const SizedBox(height: 6),
            Text(
              '写成 3000 或 3000.00 都行；留空或写 0 等于撤掉。',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey<String>('budget-limit-confirm'),
                onPressed: parsed == null
                    ? null
                    : () => Navigator.of(context).pop(parsed),
                child: const Text('定下'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryPickSheet extends StatelessWidget {
  const _CategoryPickSheet({required this.categories});

  final List<CategoryModel> categories;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Container(
      key: const ValueKey<String>('budget-category-pick-sheet'),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      // 【V23 / P4】顶沿一道微拟态高光，与概览卡同一套语言。
      decoration: AppTheme.sheetDecoration(scheme),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const SizedBox(height: 14),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '给哪一类定预算',
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: ListView.builder(
              padding: const EdgeInsets.only(bottom: 20),
              itemCount: categories.length,
              itemBuilder: (BuildContext ctx, int i) {
                final CategoryModel c = categories[i];
                return ListTile(
                  key: ValueKey<String>('budget-pick-${c.id}'),
                  title: Text(c.name, style: theme.textTheme.bodyMedium),
                  onTap: () => Navigator.of(ctx).pop(c),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

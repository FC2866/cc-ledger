import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../app/providers.dart';
import '../../../../core/money.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../../../shared/widgets/quick_pick_bar.dart';
import '../../../projects/data/models/project_model.dart';
import '../../../projects/presentation/providers/project_providers.dart';
import '../../data/models/account_model.dart';
import '../../data/models/category_model.dart';
import '../../data/models/recurring_plan_model.dart';
import '../../data/models/transaction_model.dart';
import '../../domain/recurrence_schedule.dart';
import '../providers/account_providers.dart';
import '../providers/category_providers.dart';
import '../providers/recurring_providers.dart';

/// 新建 / 编辑周期账单计划（指令 22 一②）。
///
/// 表单只收「这个账单长什么样」和「多久来一次」，
/// 下一次到期日由 [RecurrenceSchedule] 算 —— 不让用户手填日期，
/// 那是让他替我们做算术，而且手填的日期和「每月 15 日」很快就会打架。
class RecurringPlanEditor extends ConsumerStatefulWidget {
  const RecurringPlanEditor({super.key, this.plan});

  /// 非空 = 编辑现有计划。
  final RecurringPlanModel? plan;

  static Future<bool?> show(BuildContext context, {RecurringPlanModel? plan}) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext context) => RecurringPlanEditor(plan: plan),
    );
  }

  @override
  ConsumerState<RecurringPlanEditor> createState() =>
      _RecurringPlanEditorState();
}

class _RecurringPlanEditorState extends ConsumerState<RecurringPlanEditor> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _name =
      TextEditingController(text: widget.plan?.name ?? '');
  late final TextEditingController _amount = TextEditingController(
    text: widget.plan == null || widget.plan!.amountCents == 0
        ? ''
        : widget.plan!.amountText,
  );
  late final TextEditingController _note =
      TextEditingController(text: widget.plan?.note ?? '');

  late TransactionType _type = widget.plan?.type ?? TransactionType.expense;
  late RecurrenceFrequency _frequency =
      widget.plan?.frequency ?? RecurrenceFrequency.monthly;
  late int _dayOfMonth = widget.plan?.dayOfMonth ?? DateTime.now().day;
  late int _dayOfWeek = widget.plan?.dayOfWeek ?? DateTime.now().weekday;

  String? _categoryId;
  String? _accountId;
  String? _projectId;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _categoryId = widget.plan?.categoryId;
    _accountId = widget.plan?.accountId;
    _projectId = widget.plan?.projectId;
  }

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);

    final int cents = Money.fromYuan(double.tryParse(_amount.text.trim()) ?? 0);
    try {
      final RecurringPlanNotifier notifier =
          ref.read(recurringPlanListProvider.notifier);
      final RecurringPlanModel? existing = widget.plan;
      if (existing == null) {
        await notifier.addPlan(
          RecurringPlanModel.create(
            name: _name.text.trim(),
            type: _type,
            amount: cents / 100,
            categoryId: _type == TransactionType.transfer ? null : _categoryId,
            accountId: _accountId,
            projectId: _projectId,
            note: _note.text.trim().isEmpty ? null : _note.text.trim(),
            frequency: _frequency,
            dayOfWeek:
                _frequency == RecurrenceFrequency.weekly ? _dayOfWeek : null,
            dayOfMonth:
                _frequency == RecurrenceFrequency.monthly ? _dayOfMonth : null,
          ).copyWith(amountCents: cents),
        );
      } else {
        // 改了频率或日子，下一次到期日必须跟着重算：
        // 只改字段不重算，会出现「设成每周三、下次却还在 15 号」这种自相矛盾的计划。
        final RecurringPlanModel base = existing.copyWith(
          name: _name.text.trim(),
          type: _type,
          amountCents: cents,
          categoryId: _type == TransactionType.transfer ? null : _categoryId,
          accountId: _accountId,
          projectId: _projectId,
          note: _note.text.trim().isEmpty ? null : _note.text.trim(),
          frequency: _frequency,
          dayOfWeek:
              _frequency == RecurrenceFrequency.weekly ? _dayOfWeek : null,
          dayOfMonth:
              _frequency == RecurrenceFrequency.monthly ? _dayOfMonth : null,
        );
        await notifier.updatePlan(
          base.copyWith(
            nextDueAt: RecurrenceSchedule.firstDueOnOrAfter(
              fromMs: ref.read(nowMsProvider)(),
              frequency: _frequency,
              dayOfWeek:
                  _frequency == RecurrenceFrequency.weekly ? _dayOfWeek : null,
              dayOfMonth: _frequency == RecurrenceFrequency.monthly
                  ? _dayOfMonth
                  : null,
            ),
          ),
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存失败：' + error.toString())),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<AccountModel> accounts = ref
        .watch(accountListNotifierProvider)
        .maybeWhen(
          data: (List<AccountModel> all) =>
              all.where((AccountModel a) => a.isActive).toList(growable: false),
          orElse: () => const <AccountModel>[],
        );
    final List<CategoryModel> categories = ref
        .watch(categoriesOfTypeProvider(
          _type == TransactionType.income
              ? CategoryType.income
              : CategoryType.expense,
        ))
        .maybeWhen(
          data: (List<CategoryModel> all) => all,
          orElse: () => const <CategoryModel>[],
        );
    final List<ProjectModel> projects = ref
        .watch(projectListNotifierProvider)
        .maybeWhen(
          data: (List<ProjectModel> all) =>
              all.where((ProjectModel p) => p.isActive).toList(growable: false),
          orElse: () => const <ProjectModel>[],
        );

    AccountModel? account;
    for (final AccountModel a in accounts) {
      if (a.id == _accountId) account = a;
    }
    CategoryModel? category;
    for (final CategoryModel c in categories) {
      if (c.id == _categoryId) category = c;
    }
    ProjectModel? project;
    for (final ProjectModel p in projects) {
      if (p.id == _projectId) project = p;
    }

    return AlertDialog(
      key: const ValueKey<String>('recurring-editor'),
      title: Text(widget.plan == null ? '新建周期账单' : '编辑周期账单'),
      content: SizedBox(
        width: 360,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                TextFormField(
                  key: const ValueKey<String>('recurring-name-field'),
                  controller: _name,
                  autofocus: true,
                  maxLength: 16,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: '名称',
                    hintText: '例如：房租',
                    counterText: '',
                  ),
                  validator: (String? value) {
                    final String text = (value ?? '').trim();
                    if (text.isEmpty) return '给这个账单起个名字';
                    return null;
                  },
                ),
                const SizedBox(height: 10),
                TextFormField(
                  key: const ValueKey<String>('recurring-amount-field'),
                  controller: _amount,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                  ],
                  decoration: const InputDecoration(
                    labelText: '每次金额（元）',
                    prefixText: '￥',
                  ),
                  validator: (String? value) {
                    final String text = (value ?? '').trim();
                    if (text.isEmpty) return '填个金额';
                    final double? parsed = double.tryParse(text);
                    if (parsed == null) return '填个数字';
                    if (parsed <= 0) return '金额要大于 0';
                    if (parsed > 100000000) return '数字太大了';
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                _TypeRow(
                  value: _type,
                  onChanged: (TransactionType type) => setState(() {
                    _type = type;
                    // 分类按收支分档，切档后旧 id 不属于新档，必须清掉。
                    _categoryId = null;
                  }),
                ),
                const SizedBox(height: 12),
                _FrequencyRow(
                  frequency: _frequency,
                  dayOfMonth: _dayOfMonth,
                  dayOfWeek: _dayOfWeek,
                  onFrequencyChanged: (RecurrenceFrequency f) =>
                      setState(() => _frequency = f),
                  onDayOfMonthChanged: (int day) =>
                      setState(() => _dayOfMonth = day),
                  onDayOfWeekChanged: (int day) =>
                      setState(() => _dayOfWeek = day),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    QuickPickPill(
                      key: const ValueKey<String>('recurring-account-pill'),
                      label: account?.name ?? '选择账户',
                      icon: account?.icon,
                      fallbackIcon: Icons.account_balance_wallet_outlined,
                      placeholder: account == null,
                      onTap: () async {
                        final AccountModel? picked =
                            await showQuickPickSheet<AccountModel>(
                          context: context,
                          title: '选账户',
                          selected: account,
                          items: <QuickPickItem<AccountModel>>[
                            for (final AccountModel a in accounts)
                              QuickPickItem<AccountModel>(
                                id: a.id,
                                value: a,
                                label: a.name,
                                icon: a.icon,
                                fallbackIcon:
                                    Icons.account_balance_wallet_outlined,
                                hint: a.balanceText,
                              ),
                          ],
                          emptyHint: '还没有可用账户',
                        );
                        if (picked != null) {
                          setState(() => _accountId = picked.id);
                        }
                      },
                    ),
                    if (_type != TransactionType.transfer)
                      QuickPickPill(
                        key: const ValueKey<String>('recurring-category-pill'),
                        label: category?.name ?? '选择分类',
                        icon: category?.icon,
                        fallbackIcon: Icons.category_outlined,
                        placeholder: category == null,
                        onTap: () async {
                          final CategoryModel? picked =
                              await showQuickPickSheet<CategoryModel>(
                            context: context,
                            title: '选分类',
                            selected: category,
                            items: <QuickPickItem<CategoryModel>>[
                              for (final CategoryModel c in categories)
                                QuickPickItem<CategoryModel>(
                                  id: c.id,
                                  value: c,
                                  label: c.name,
                                  icon: c.icon,
                                  fallbackIcon: Icons.category_outlined,
                                ),
                            ],
                          );
                          if (picked != null) {
                            setState(() => _categoryId = picked.id);
                          }
                        },
                      ),
                    QuickPickPill(
                      key: const ValueKey<String>('recurring-project-pill'),
                      label: project?.name ?? '个人日常',
                      icon: project == null ? 'personal' : 'project',
                      fallbackIcon: Icons.folder_outlined,
                      placeholder: project == null,
                      onTap: () async {
                        final ProjectModel? picked =
                            await showQuickPickSheet<ProjectModel>(
                          context: context,
                          title: '归属到',
                          selected: project,
                          items: <QuickPickItem<ProjectModel>>[
                            for (final ProjectModel p in projects)
                              QuickPickItem<ProjectModel>(
                                id: p.id,
                                value: p,
                                label: p.name,
                                icon: 'project',
                                fallbackIcon: Icons.folder_outlined,
                              ),
                          ],
                          emptyHint: '还没有项目；不选就是个人日常',
                        );
                        // 弹层里关掉 = 不改；想回「个人日常」用右侧的清除按钮。
                        if (picked != null) {
                          setState(() => _projectId = picked.id);
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey<String>('recurring-note-field'),
                  controller: _note,
                  maxLength: 40,
                  decoration: const InputDecoration(
                    labelText: '备注（可选）',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '到期只在首页提醒，不会自己往账本里记账。',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('recurring-editor-cancel'),
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('recurring-editor-save'),
          onPressed: _saving ? null : _submit,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('保存'),
        ),
      ],
    );
  }
}

class _TypeRow extends StatelessWidget {
  const _TypeRow({required this.value, required this.onChanged});

  final TransactionType value;
  final ValueChanged<TransactionType> onChanged;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Row(
      children: <Widget>[
        for (final TransactionType type in <TransactionType>[
          TransactionType.expense,
          TransactionType.income,
          TransactionType.transfer,
        ])
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: InkWell(
                key: ValueKey<String>('recurring-type-' + type.value),
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                onTap: () => onChanged(type),
                child: Container(
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: type == value
                        ? scheme.primary.withValues(alpha: 0.16)
                        : AppTheme.raisedFill(scheme),
                    borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                    border: Border.all(
                      color:
                          type == value ? scheme.primary : Colors.transparent,
                    ),
                  ),
                  child: Text(
                    type == TransactionType.expense
                        ? '支出'
                        : type == TransactionType.income
                            ? '收入'
                            : '转账',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight:
                              type == value ? FontWeight.w600 : FontWeight.w400,
                        ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 「多久来一次」这一整块：频率胶囊 + 日期胶囊。
///
/// 以前这里是两个撑满宽度的长条 + 31 个日期小方块平铺。
/// 360 宽的弹窗里两个长条各占 174px，而它们只有「每周」「每月」四个字；
/// 31 个方块则铺成四五行，把一个只需要「几号」的信息撑成了整屏最高的字段。
/// 现在频率靠左排成短胶囊，日期收成一枚「15 日」胶囊，点开才展开网格 ——
/// 一行放得下，且点日期这一步本来也不需要常驻。
class _FrequencyRow extends StatelessWidget {
  const _FrequencyRow({
    required this.frequency,
    required this.dayOfMonth,
    required this.dayOfWeek,
    required this.onFrequencyChanged,
    required this.onDayOfMonthChanged,
    required this.onDayOfWeekChanged,
  });

  final RecurrenceFrequency frequency;
  final int dayOfMonth;
  final int dayOfWeek;
  final ValueChanged<RecurrenceFrequency> onFrequencyChanged;
  final ValueChanged<int> onDayOfMonthChanged;
  final ValueChanged<int> onDayOfWeekChanged;

  bool get _weekly => frequency == RecurrenceFrequency.weekly;

  /// 胶囊上显示的日期：周维度写「周三」，月维度写「15 日」。
  String get _dayLabel =>
      _weekly ? kWeekdayShortNames[dayOfWeek] : '$dayOfMonth 日';

  Future<void> _openDayPicker(BuildContext context) async {
    final int? picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _DayPickerSheet(
        weekly: _weekly,
        selected: _weekly ? dayOfWeek : dayOfMonth,
      ),
    );
    if (picked == null) return;
    if (_weekly) {
      onDayOfWeekChanged(picked);
    } else {
      onDayOfMonthChanged(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        for (final RecurrenceFrequency f in RecurrenceFrequency.values)
          _Pill(
            itemKey: 'recurring-freq-${f.value}',
            label: f.label,
            selected: f == frequency,
            onTap: () => onFrequencyChanged(f),
          ),
        _Pill(
          itemKey: 'recurring-day-pill',
          label: _dayLabel,
          selected: false,
          icon: Icons.event_outlined,
          onTap: () => _openDayPicker(context),
        ),
      ],
    );
  }
}

/// 短胶囊：宽度随文字，不撑满。
///
/// 频率只有两个选项、每项四个字，撑满一行既浪费横向空间，
/// 又让「这是二选一」这件事看起来像两个分区。
class _Pill extends StatelessWidget {
  const _Pill({
    required this.itemKey,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String itemKey;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color fg = selected ? scheme.primary : scheme.onSurface;
    // 和筛选胶囊同构：同一个 0.94 的按压手感，两处不该有差别。
    return PressableScale(
      scale: AppTheme.pressScaleSmall,
      child: InkWell(
        key: ValueKey<String>(itemKey),
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        onTap: onTap,
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected
                ? scheme.primary.withValues(alpha: 0.16)
                : AppTheme.raisedFill(scheme),
            borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            border: Border.all(
              color: selected ? scheme.primary : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(icon, size: 14, color: scheme.onSurfaceVariant),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: fg,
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

/// 日期选择弹层：周维度一行七天，月维度七列五行。
///
/// 之所以用弹层而不是常驻网格：31 个数字平铺会占掉四五行高度，
/// 而「这个账单是每月几号」只在建计划时改一次。收起后一行胶囊就够。
class _DayPickerSheet extends StatelessWidget {
  const _DayPickerSheet({required this.weekly, required this.selected});

  final bool weekly;
  final int selected;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final int count = weekly ? 7 : 31;
    return Container(
      key: const ValueKey<String>('recurring-day-sheet'),
      // 【V23 / P4】弹层底走 surfaceRaised（深色 #23262F、浅色 #F1F3F8），
      // 和筛选面板同一档，也才有地方让下面的日期格再离开一阶；再叠一道
      // 顶部内高光，把「从底部推上来」的实体感补齐。
      decoration: AppTheme.sheetDecoration(scheme),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: scheme.outlineVariant,
                    borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                weekly ? '每周哪天' : '每月几号',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (BuildContext ctx, BoxConstraints box) {
                  const double gap = 8;
                  final double cell = (box.maxWidth - gap * 6) / 7;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: <Widget>[
                      for (int i = 1; i <= count; i++)
                        _DayCell(
                          itemKey:
                              (weekly ? 'recurring-dow-' : 'recurring-dom-') +
                                  i.toString(),
                          label: weekly ? kWeekdayShortNames[i] : i.toString(),
                          width: cell,
                          selected: i == selected,
                          onTap: () => Navigator.of(ctx).pop(i),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 弹层网格里的一格。宽度由外层按七等分算好传进来 ——
/// 定宽才能让 31 个数字排成整齐的 5 行，不然每个数字宽度不同会歪。
class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.itemKey,
    required this.label,
    required this.width,
    required this.selected,
    required this.onTap,
  });

  final String itemKey;
  final String label;
  final double width;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    // 31 个格子连成一片，按下去只换色的话看不出是哪一格接住了手指。
    return PressableScale(
      scale: AppTheme.pressScaleSmall,
      child: InkWell(
        key: ValueKey<String>(itemKey),
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        onTap: onTap,
        child: Container(
          width: width,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? scheme.primary.withValues(alpha: 0.16)
                // 原来读 scheme.surface（深色就是页面底 #0F1115），31 个格子
                // 在弹层上像 31 个洞；改成 raisedFill，格子比面板离开一档。
                : AppTheme.raisedFill(scheme),
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            border: Border.all(
              color: selected ? scheme.primary : Colors.transparent,
            ),
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: selected ? scheme.primary : scheme.onSurface,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
          ),
        ),
      ),
    );
  }
}

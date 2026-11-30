import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/assistant_defaults_provider.dart';
import '../../../shared/utils/app_page_route.dart';
import '../../../shared/widgets/ledger_app_bar.dart';
import '../../../shared/widgets/settings_group_card.dart';
import '../../transactions/data/models/account_model.dart';
import '../../transactions/data/models/category_model.dart';
import '../../transactions/presentation/providers/account_providers.dart';
import '../../transactions/presentation/providers/category_providers.dart';
import 'widgets/settings_controls.dart';

/// 记账默认值（V36 从设置主页拆出来的二级页）。
///
/// 【为什么值得单独一页】这三行设一次管很久，日常几乎不再进来；而它们
/// 回答的是「记账页一开始替我选了什么」，跟主页「外观 / 首页 / 云同步」
/// 不是同一类事。留在主页的代价是每天要改的东西被往后挤了一屏。
///
/// 【为什么状态留在主页】主页那一行仍显示「已设 n/3」，用户不必点进来
/// 才知道自己配过没有 —— 这是二级页最容易踩的坑：藏得太深，等于没设。
class AssistantDefaultsScreen extends ConsumerWidget {
  const AssistantDefaultsScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const AssistantDefaultsScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AssistantDefaults defaults =
        ref.watch(assistantDefaultsProvider).valueOrNull ??
            const AssistantDefaults();
    final List<AccountModel> accounts =
        ref.watch(accountListNotifierProvider).valueOrNull ??
            const <AccountModel>[];
    final List<CategoryModel> categories =
        ref.watch(categoryListNotifierProvider).valueOrNull ??
            const <CategoryModel>[];

    final String accountName = _nameOfAccount(accounts, defaults.accountId);
    final String expenseName =
        _nameOfCategory(categories, defaults.expenseCategoryId);
    final String incomeName =
        _nameOfCategory(categories, defaults.incomeCategoryId);

    final int filled = <String>[accountName, expenseName, incomeName]
        .where((String name) => name.isNotEmpty)
        .length;

    return Scaffold(
      key: const ValueKey<String>('assistant-defaults-screen'),
      appBar: const LedgerAppBar(
        title: '记账默认值',
        subtitle: '记账页一开始替你选好的账户与分类',
      ),
      body: ListView(
        key: const ValueKey<String>('assistant-defaults-body'),
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 40),
        children: <Widget>[
          const SettingsSectionHeader(
            key: ValueKey<String>('assistant-defaults-account-group'),
            title: '账户',
            subtitle: '没说用什么付时，记账页默认从这里走',
            subtitleGap: 6,
          ),
          SettingsGroupCard(
            children: <Widget>[
              ListTile(
                key: const ValueKey<String>('assistant-defaults-account'),
                leading: const SettingsIconTile(
                  Icons.account_balance_wallet_outlined,
                  SettingsTileTint.blue,
                ),
                title: const Text('默认支付账户'),
                subtitle: Text(
                  accountName.isEmpty ? '每次自己选' : '记账时默认从这里走',
                ),
                trailing: SettingsTrailingValue(
                  valueKey: 'assistant-defaults-account-value',
                  text: accountName,
                ),
                onTap: () async {
                  final SettingsPickResult result = await pickSetting(
                    context,
                    title: '默认支付账户',
                    items: <SettingsPickItem>[
                      for (final AccountModel a in accounts)
                        if (a.isActive)
                          SettingsPickItem(id: a.id, label: a.name),
                    ],
                    selectedId: defaults.accountId,
                    sheetKey:
                        const ValueKey<String>('assistant-defaults-pick-sheet'),
                  );
                  if (!result.changed) return;
                  await ref
                      .read(assistantDefaultsProvider.notifier)
                      .setAccount(result.id);
                },
              ),
            ],
          ),
          const SettingsSectionHeader(
            key: ValueKey<String>('assistant-defaults-category-group'),
            title: '分类',
            subtitle: '支出和收入各记一个，分开设是因为它们是两套分类',
            subtitleGap: 6,
          ),
          SettingsGroupCard(
            children: <Widget>[
              ListTile(
                key: const ValueKey<String>(
                    'assistant-defaults-category-expense'),
                leading: const SettingsIconTile(
                  Icons.restaurant_outlined,
                  SettingsTileTint.orange,
                ),
                title: const Text('默认支出分类'),
                subtitle: Text(
                  expenseName.isEmpty ? '每次自己选' : '支出默认归到这里',
                ),
                trailing: SettingsTrailingValue(
                  valueKey: 'assistant-defaults-category-expense-value',
                  text: expenseName,
                ),
                onTap: () async {
                  final SettingsPickResult result = await pickSetting(
                    context,
                    title: '默认支出分类',
                    items: <SettingsPickItem>[
                      for (final CategoryModel c in categories)
                        if (c.type == CategoryType.expense && !c.isArchived)
                          SettingsPickItem(
                            id: c.id,
                            label: c.name,
                            icon: c.icon,
                          ),
                    ],
                    selectedId: defaults.expenseCategoryId,
                    sheetKey:
                        const ValueKey<String>('assistant-defaults-pick-sheet'),
                  );
                  if (!result.changed) return;
                  await ref
                      .read(assistantDefaultsProvider.notifier)
                      .setCategory(
                        isExpense: true,
                        categoryId: result.id,
                      );
                },
              ),
              ListTile(
                key: const ValueKey<String>(
                    'assistant-defaults-category-income'),
                leading: const SettingsIconTile(
                  Icons.savings_outlined,
                  SettingsTileTint.green,
                ),
                title: const Text('默认收入分类'),
                subtitle: Text(
                  incomeName.isEmpty ? '每次自己选' : '收入默认归到这里',
                ),
                trailing: SettingsTrailingValue(
                  valueKey: 'assistant-defaults-category-income-value',
                  text: incomeName,
                ),
                onTap: () async {
                  final SettingsPickResult result = await pickSetting(
                    context,
                    title: '默认收入分类',
                    items: <SettingsPickItem>[
                      for (final CategoryModel c in categories)
                        if (c.type == CategoryType.income && !c.isArchived)
                          SettingsPickItem(
                            id: c.id,
                            label: c.name,
                            icon: c.icon,
                          ),
                    ],
                    selectedId: defaults.incomeCategoryId,
                    sheetKey:
                        const ValueKey<String>('assistant-defaults-pick-sheet'),
                  );
                  if (!result.changed) return;
                  await ref
                      .read(assistantDefaultsProvider.notifier)
                      .setCategory(
                        isExpense: false,
                        categoryId: result.id,
                      );
                },
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              filled == 0
                  ? '三项都还没设。设好之后，记账页一打开就已经选好账户与分类，'
                      '「聊聊」记账和自动记账也按同一套默认值走。'
                  : '已设 $filled / 3 项。改任意一项都不会影响已经记好的账，'
                      '只影响之后新记的。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
            ),
          ),
        ],
      ),
    );
  }

  /// 账户名。找不到（已被删）或已停用时返回空串，界面上退回「每次自己选」——
  /// 显示一个已经不在的账户名比显示「没设」更让人困惑。
  static String _nameOfAccount(List<AccountModel> accounts, String? id) {
    if (id == null) return '';
    for (final AccountModel a in accounts) {
      if (a.id == id) return a.isActive ? a.name : '';
    }
    return '';
  }

  static String _nameOfCategory(List<CategoryModel> categories, String? id) {
    if (id == null) return '';
    for (final CategoryModel c in categories) {
      if (c.id == id) return c.isArchived ? '' : c.name;
    }
    return '';
  }
}

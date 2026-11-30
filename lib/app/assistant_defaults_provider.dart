import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/network/secure_key_value_store.dart';
import '../core/network/webdav_providers.dart';

/// 记账默认值：默认账户、默认支出分类、默认收入分类（V31）。
///
/// 【为什么需要它】说一句「今天花了 15 吃饭」，如果每次都要求用户在卡片上
/// 再点一次账户和分类，那这句话就只省了打字，没省操作。默认值把「每次都要
/// 选的两格」变成「只在这次不同的时候才选」。
///
/// 【为什么三个键分开存】和 DashboardLayout 同一个理由：以后加第四项时，
/// 老用户不会因为整包 JSON 解析失败而同时丢掉三个已有选择。
///
/// 【为什么存 id 而不是名字】账户和分类都能被用户改名。存名字的话，改完名
/// 默认值就静默失效；存 id 至少还能被上层校验「这个 id 还在不在、还活不活跃」。
@immutable
class AssistantDefaults {
  const AssistantDefaults({
    this.accountId,
    this.expenseCategoryId,
    this.incomeCategoryId,
  });

  /// 默认支付账户。null = 没设过，落回「第一个可用账户」。
  final String? accountId;

  /// 默认支出分类。null = 不兜底，让用户自己选（猜错分类比多问一句贵）。
  final String? expenseCategoryId;

  /// 默认收入分类。
  final String? incomeCategoryId;

  String? categoryIdFor({required bool isExpense}) =>
      isExpense ? expenseCategoryId : incomeCategoryId;

  bool get isAccountSet => accountId != null && accountId!.isNotEmpty;

  AssistantDefaults copyWith({
    String? accountId,
    String? expenseCategoryId,
    String? incomeCategoryId,
    bool clearAccount = false,
    bool clearExpenseCategory = false,
    bool clearIncomeCategory = false,
  }) {
    return AssistantDefaults(
      accountId: clearAccount ? null : (accountId ?? this.accountId),
      expenseCategoryId: clearExpenseCategory
          ? null
          : (expenseCategoryId ?? this.expenseCategoryId),
      incomeCategoryId: clearIncomeCategory
          ? null
          : (incomeCategoryId ?? this.incomeCategoryId),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AssistantDefaults &&
      other.accountId == accountId &&
      other.expenseCategoryId == expenseCategoryId &&
      other.incomeCategoryId == incomeCategoryId;

  @override
  int get hashCode =>
      Object.hash(accountId, expenseCategoryId, incomeCategoryId);
}

class AssistantDefaultsNotifier extends AsyncNotifier<AssistantDefaults> {
  static const String accountKey = 'settings.assistant.account';
  static const String expenseKey = 'settings.assistant.category.expense';
  static const String incomeKey = 'settings.assistant.category.income';

  @override
  Future<AssistantDefaults> build() async {
    final SecureKeyValueStore store = ref.watch(secureKeyValueStoreProvider);
    final List<String?> raw = await Future.wait<String?>(<Future<String?>>[
      store.read(accountKey),
      store.read(expenseKey),
      store.read(incomeKey),
    ]);
    return AssistantDefaults(
      accountId: _orNull(raw[0]),
      expenseCategoryId: _orNull(raw[1]),
      incomeCategoryId: _orNull(raw[2]),
    );
  }

  static String? _orNull(String? value) {
    if (value == null || value.isEmpty) return null;
    return value;
  }

  Future<void> setAccount(String? accountId) async {
    await _write(accountKey, accountId);
    state = AsyncValue<AssistantDefaults>.data(
      _current.copyWith(
        accountId: accountId,
        clearAccount: accountId == null,
      ),
    );
  }

  Future<void> setCategory(
      {required bool isExpense, String? categoryId}) async {
    await _write(isExpense ? expenseKey : incomeKey, categoryId);
    state = AsyncValue<AssistantDefaults>.data(
      _current.copyWith(
        expenseCategoryId: isExpense ? categoryId : null,
        incomeCategoryId: isExpense ? null : categoryId,
        clearExpenseCategory: isExpense && categoryId == null,
        clearIncomeCategory: !isExpense && categoryId == null,
      ),
    );
  }

  AssistantDefaults get _current =>
      state.valueOrNull ?? const AssistantDefaults();

  Future<void> _write(String key, String? value) async {
    final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
    if (value == null || value.isEmpty) {
      await store.delete(key);
    } else {
      await store.write(key, value);
    }
  }
}

final AsyncNotifierProvider<AssistantDefaultsNotifier, AssistantDefaults>
    assistantDefaultsProvider =
    AsyncNotifierProvider<AssistantDefaultsNotifier, AssistantDefaults>(
  AssistantDefaultsNotifier.new,
);

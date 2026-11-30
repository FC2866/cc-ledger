import 'package:flutter/foundation.dart';

import '../../../transactions/data/models/account_model.dart';
import '../../../transactions/data/models/category_model.dart';
import '../../../transactions/data/models/transaction_model.dart';
import '../../../transactions/data/transaction_dao.dart';
import '../../../../app/assistant_defaults_provider.dart';
import '../capture_lexicon.dart';
import '../models/capture_candidate.dart';
import 'capture_deduplicator.dart';
import 'capture_text_parser.dart';

/// 自动记账的业务流水线：候选文本 → 草稿 → 落库。
///
/// 【为什么把这条链从界面里拆出来】三处要用同一条链：
/// 原生无障碍服务上报、设置页的「模拟捕获测试」、冷启动补漏。
/// 如果链写在某个 Widget 的 onTap 里，另外两处只能复制一遍 ——
/// 复制出去的那份迟早跟主路径跑偏（去重表各一份、默认值各一套）。
///
/// 【为什么去重器住在这里】去重是「同一笔只能记一次」的最后一道闸。
/// 它必须和落库在同一个对象里，中间不能跨界面实例化 ——
/// 换一个实例，冷却窗口就是空的。
class AutoCaptureEngine {
  AutoCaptureEngine({required TransactionDao transactions})
      : _transactions = transactions;

  final TransactionDao _transactions;

  final CaptureDeduplicator _dedup = CaptureDeduplicator();

  /// 一次解析的结果：要么给出草稿，要么说明为什么不出。
  ///
  /// 【为什么要带 reason 而不是直接返回 null】设置页的模拟测试需要
  /// 告诉用户「这句文案为什么没被认出来」。静默返回 null 会让那个入口
  /// 变成「点一下什么都不发生」的黑洞。
  AutoCaptureOutcome interpret(
    CaptureCandidate candidate, {
    required List<CategoryModel> categories,
    required List<AccountModel> accounts,
    required AssistantDefaults defaults,
    bool payOnly = true,
  }) {
    // 【第一道闸：源头白名单】只记微信与支付宝的付款时，别的 App 一屏
    // 都不看。判据是包名，判得比文案早、也比文案确定 —— 页面上写多少句
    // 「支付成功」都不影响它来自哪个 App。
    //
    // 【为什么放在引擎而不只放原生】原生那道闸省电，这道闸保证「不漏规则」：
    // 原生白名单是升级时才推过去的，老版本原生侧读不到这个键就成了 false；
    // 用户从设置页的「模拟捕获」造出来的候选也根本不经过原生。两处判据同源，
    // 都由 kPayOnlyPackages 决定。
    // 【关掉 = 全不记，不是「退回所有平台」】V44 曾把关读成老行为，
    // 那样一关闸就等于把手机里每一块会显示金额的屏幕都抄一遍。
    // 现在这颗开关的两种取值都是收窄：开→只留两个 App，关→一个不留。
    if (!payOnly) {
      return const AutoCaptureOutcome.rejected('只记付款已关闭，不采集');
    }
    if (!isPayOnlyPackage(candidate.packageName) &&
        !isSimulatedPackage(candidate.packageName)) {
      return const AutoCaptureOutcome.rejected('只记微信 / 支付宝的付款');
    }
    final CaptureDraft? parsed = CaptureTextParser(
      categories: categories,
      accounts: accounts,
      packageName: candidate.packageName,
      payOnly: payOnly,
    ).parse(candidate);
    if (parsed == null) {
      return const AutoCaptureOutcome.rejected('没从这段文字里认出金额');
    }
    final CaptureDraft filled = _withDefaults(parsed, accounts, defaults);
    if (!filled.isReady) {
      return const AutoCaptureOutcome.rejected('金额为 0，不当作一笔');
    }
    if (_dedup.isDuplicate(filled)) {
      return AutoCaptureOutcome.duplicate(filled);
    }
    return AutoCaptureOutcome.draft(filled);
  }

  /// 把「猜不出来」的两格补上默认值。
  ///
  /// 【为什么不补分类就报错】自动捕获最常见的失败不是金额认错，
  /// 而是分类猜不出来（商户名跟分类名毫无关系）。让这一笔卡在「缺分类」
  /// 上，等于自动记账对一半的支付都失效。分类留空可以事后整理，
  /// 而漏记的那一笔是补不回来的。
  CaptureDraft _withDefaults(
    CaptureDraft draft,
    List<AccountModel> accounts,
    AssistantDefaults defaults,
  ) {
    String? accountId = draft.accountId;
    String? accountName = draft.accountName;
    if (accountId == null) {
      final String? fallback = _pickAccountId(accounts, defaults.accountId);
      if (fallback != null) {
        accountId = fallback;
        accountName = _accountName(accounts, fallback);
      }
    }
    return draft.copyWith(
      accountId: accountId,
      accountName: accountName,
    );
  }

  /// 默认账户优先，其次是第一个可用账户。
  ///
  /// 【为什么不再往后兜】没有账户时不能编一个 id 出来 —— DAO 会以
  /// 「账户不存在」整体回滚，用户看到的是一个莫名其妙的失败提示。
  static String? _pickAccountId(
      List<AccountModel> accounts, String? preferred) {
    if (preferred != null) {
      for (final AccountModel a in accounts) {
        if (a.id == preferred && a.isActive) return a.id;
      }
    }
    for (final AccountModel a in accounts) {
      if (a.isActive) return a.id;
    }
    return null;
  }

  static String? _accountName(List<AccountModel> accounts, String id) {
    for (final AccountModel a in accounts) {
      if (a.id == id) return a.name;
    }
    return null;
  }

  /// 落库。返回新流水的 id。
  ///
  /// 【为什么先 remember 再写库】写库失败（账户被删、数据库忙）时，
  /// 这条仍然要留在冷却窗口里：用户下一步是手动补记，而原生层在同一屏
  /// 上还会继续上报。不先钉住，等于一次支付弹十次框。
  Future<String> commit(CaptureDraft draft) async {
    if (draft.accountId == null) {
      throw StateError('没有可用账户，先建一个账户再自动记账');
    }
    _dedup.remember(draft);
    final TransactionModel saved = await _transactions.insertTransaction(
      TransactionModel.createFromCents(
        amountCents: draft.amountCents,
        type:
            draft.isExpense ? TransactionType.expense : TransactionType.income,
        categoryId: draft.categoryId,
        accountId: draft.accountId,
        date: draft.capturedAtMs,
        note: draft.note.isEmpty ? null : draft.note,
        sourceType: TransactionSource.autoCapture,
        rawInput: draft.rawText,
      ),
    );
    return saved.id;
  }

  /// 用户点了「忽略」：这一笔在本轮冷却期内不再问。
  void forget(CaptureDraft draft) => _dedup.remember(draft);

  /// 关掉总开关时清空冷却表。
  void reset() => _dedup.reset();
}

/// 解析结果的三种去向。
@immutable
class AutoCaptureOutcome {
  const AutoCaptureOutcome.draft(this.draft)
      : isDuplicate = false,
        reason = null;

  const AutoCaptureOutcome.duplicate(this.draft)
      : isDuplicate = true,
        reason = '刚刚已经捕获过同一笔';

  const AutoCaptureOutcome.rejected(this.reason)
      : draft = null,
        isDuplicate = false;

  /// 可用草稿。duplicate 时也有值，供界面判断「这条是不是重复的」。
  final CaptureDraft? draft;

  /// 命中了冷却窗口。
  final bool isDuplicate;

  /// 没出草稿的原因。
  final String? reason;

  bool get hasDraft => draft != null && !isDuplicate;
}

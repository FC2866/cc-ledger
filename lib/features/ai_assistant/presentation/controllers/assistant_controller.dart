/// 「聊聊」的会话与动作编排。
///
/// 【它只做三件事】把一句话变成一条带卡片的消息、把卡片的确认/撤销接到
/// 落库服务、把状态变化写回消息列表。意图解析、查账、落库全在 domain 层，
/// 这里一行账务逻辑都不写 —— 一旦这层开始「顺手算一下合计」，两套口径就
/// 开始了。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../../app/assistant_defaults_provider.dart';
import '../../../../app/providers.dart';
import '../../../transactions/data/models/account_model.dart';
import '../../../transactions/data/models/category_model.dart';
import '../../../transactions/presentation/providers/account_providers.dart';
import '../../../transactions/presentation/providers/category_providers.dart';
import '../../../transactions/presentation/providers/transaction_providers.dart';
import '../../../budget/data/budget_dao.dart';
import '../../../budget/data/models/budget_models.dart';
import '../../domain/models/assistant_message.dart';
import '../../domain/models/cleaning_candidate.dart';
import '../../domain/models/insight_card_data.dart';
import '../../domain/models/parsed_intent.dart';
import '../../domain/models/transfer_draft.dart';
import '../../domain/models/tx_draft_item.dart';
import '../../domain/parsers/local_rule_parser.dart';
import '../../domain/services/assistant_commit_service.dart';
import '../../domain/services/assistant_query_service.dart';

/// 整个会话的快照。
@immutable
class AssistantSession {
  const AssistantSession({
    this.messages = const <AssistantMessage>[],
    this.busy = false,
    this.notice,
  });

  final List<AssistantMessage> messages;

  /// 正在解析 / 正在查库。只用来禁用发送按钮，不用来盖一层遮罩 ——
  /// 页面上还有历史和输入框要能读能改。
  final bool busy;

  /// 一句话反馈（"已入账 2 笔"）。由页面消费后清掉，不留历史。
  final String? notice;

  bool get isEmpty => messages.isEmpty;

  AssistantSession copyWith({
    List<AssistantMessage>? messages,
    bool? busy,
    String? notice,
    bool clearNotice = false,
  }) {
    return AssistantSession(
      messages: messages ?? this.messages,
      busy: busy ?? this.busy,
      notice: clearNotice ? null : (notice ?? this.notice),
    );
  }
}

class AssistantController extends Notifier<AssistantSession> {
  static const Uuid _uuid = Uuid();

  @override
  AssistantSession build() => const AssistantSession();

  /// 清空会话。历史消息不落库 —— 这一页的会话是一次性草稿纸，
  /// 真正的记账结果在流水里，不在聊天记录里。
  void clear() => state = const AssistantSession();

  void consumeNotice() {
    if (state.notice == null) return;
    state = state.copyWith(clearNotice: true);
  }

  // ── 发送 ─────────────────────────────────────────────────────────────

  Future<void> send(String raw) async {
    final String text = raw.trim();
    if (text.isEmpty || state.busy) return;

    final int nowMs = ref.read(nowMsProvider)();

    final AssistantMessage userMessage = AssistantMessage(
      id: _uuid.v4(),
      isUser: true,
      text: text,
      createdAtMs: nowMs,
    );
    state = state.copyWith(
      messages: <AssistantMessage>[...state.messages, userMessage],
      busy: true,
      clearNotice: true,
    );

    // 【必须 await，不能读 valueOrNull】+53 的写法是同步取值，而冷启动
    // 直接进「聊聊」页时没人 watch 过这两个列表，第一次 read 拿到的是
    // Loading，valueOrNull 就是 null —— 于是分类表是空的，句子里明明
    // 说了「吃饭」也匹配不到「餐饮」，卡片一路挂着「未分类」。
    // 这一行之差就是用户报的那个 bug 的源头。
    final List<CategoryModel> categories = await _loadCategories();
    final List<AccountModel> accounts = await _loadAccounts();

    final ParsedIntent intent = LocalRuleParser(
      categories: categories,
      accounts: accounts,
      nowMs: nowMs,
    ).parse(text);

    final AssistantDefaults defaults = await _loadDefaults();

    try {
      switch (intent.type) {
        case AssistantIntentType.recordTransaction:
          _appendDraftMessage(
            intent,
            categories: categories,
            accounts: accounts,
            defaults: defaults,
            nowMs: nowMs,
          );
        case AssistantIntentType.recordTransfer:
          _appendTransferMessage(
            intent,
            accounts: accounts,
            defaults: defaults,
            nowMs: nowMs,
          );
        case AssistantIntentType.queryTransactions:
          await _appendQueryMessage(intent, nowMs: nowMs);
        case AssistantIntentType.cleanTransactions:
          await _appendCleaningMessage(nowMs: nowMs);
        case AssistantIntentType.budgetPace:
          await _appendBudgetMessage(nowMs: nowMs);
        case AssistantIntentType.spendingInsight:
          await _appendInsightMessage(intent, nowMs: nowMs);
        case AssistantIntentType.generalHelp:
          _appendText(_helpText);
      }
    } finally {
      state = state.copyWith(busy: false);
    }
  }

  // ── 记账卡 ───────────────────────────────────────────────────────────

  /// 分类与账户都要 await 到真正加载完。
  ///
  /// 读失败（库还没开）就当空的处理：解析器少一份词表，退化成
  /// 「让用户自己选」，而不是让这句话发不出去。
  Future<List<CategoryModel>> _loadCategories() async {
    try {
      return await ref.read(categoryListNotifierProvider.future);
    } catch (_) {
      return const <CategoryModel>[];
    }
  }

  Future<List<AccountModel>> _loadAccounts() async {
    try {
      return await ref.read(accountListNotifierProvider.future);
    } catch (_) {
      return const <AccountModel>[];
    }
  }

  /// 读用户的记账默认值。读不到就当没设过 —— 默认值缺失只影响体验，
  /// 不该让这句话整条发不出去。
  Future<AssistantDefaults> _loadDefaults() async {
    try {
      return await ref.read(assistantDefaultsProvider.future);
    } catch (_) {
      return const AssistantDefaults();
    }
  }

  /// 默认值可能指向已经被删掉 / 归档的账户与分类，落用之前必须验一遍。
  ///
  /// 【为什么不能直接信 id】偏好存在钥匙串里，账户分类存在库里，两者没有
  /// 外键。用户删了「招商银行」之后，钥匙串里那条 id 就变成孤儿 —— 直接
  /// 塞进草稿，落库时 _validate 会抛「账户不存在」，用户在卡片上看到的是
  /// 一句他不理解的错。这里静默退回到「没设过」。
  CategoryModel? _validDefaultCategory(
    AssistantDefaults defaults,
    List<CategoryModel> categories, {
    required bool isExpense,
  }) {
    final String? id = defaults.categoryIdFor(isExpense: isExpense);
    if (id == null) return null;
    final CategoryType wanted =
        isExpense ? CategoryType.expense : CategoryType.income;
    for (final CategoryModel c in categories) {
      if (c.id == id && c.type == wanted && !c.isArchived) return c;
    }
    return null;
  }

  AccountModel? _validDefaultAccount(
    AssistantDefaults defaults,
    List<AccountModel> accounts,
  ) {
    final String? id = defaults.accountId;
    if (id == null) return null;
    for (final AccountModel a in accounts) {
      if (a.id == id && a.isActive) return a;
    }
    return null;
  }

  void _appendDraftMessage(
    ParsedIntent intent, {
    required List<CategoryModel> categories,
    required List<AccountModel> accounts,
    required AssistantDefaults defaults,
    required int nowMs,
  }) {
    final bool hasAmount = intent.hasAmount;

    // 分类三层：句子里认出来的 > 用户设的默认分类 > 空着让用户选。
    // 【为什么默认分类可以兜底而金额不行】分类是可改的软信息，猜错了
    // 用户在卡片上一点就改；金额猜错了会直接记错钱。所以金额永远不兜底。
    final CategoryModel? defaultCategory = _validDefaultCategory(
        defaults, categories,
        isExpense: intent.isExpense);
    final String? categoryId = intent.categoryId ?? defaultCategory?.id;
    final String? categoryName = intent.categoryName ?? defaultCategory?.name;

    // 账户三层：句子里提到的 > 默认账户 > 第一个可用账户。
    // 第一个可用账户这一层是 +53 就有的，保留它是因为大部分用户只有
    // 一个账户，问一句「用哪个付的」纯属浪费。
    final AccountModel? defaultAccount =
        _validDefaultAccount(defaults, accounts);
    final String? accountId = intent.accountId ??
        defaultAccount?.id ??
        (accounts.isEmpty ? null : accounts.first.id);
    final String? accountName = intent.accountName ??
        defaultAccount?.name ??
        (accounts.isEmpty ? null : accounts.first.name);

    // 缺什么就把它写在 hint 上，而不是替用户猜一个。猜错一次，用户在
    // 一个月后翻账时会看到一笔自己从没记过的支出 —— 比让他多点一下贵得多。
    String? hint;
    if (!hasAmount && categoryId == null) {
      hint = '没听出金额也没认出分类，帮我补一下';
    } else if (!hasAmount) {
      hint = '没听出金额，点一下补上';
    } else if (categoryId == null) {
      hint = '还没归到分类，选一个以后排行才算得准';
    }

    final ConfidenceLevel confidence = hint == null
        ? (intent.confidence == ConfidenceLevel.high
            ? ConfidenceLevel.high
            : ConfidenceLevel.medium)
        : ConfidenceLevel.low;

    final TxDraftItem draft = TxDraftItem(
      draftId: _uuid.v4(),
      amountCents: intent.amountCents ?? 0,
      isExpense: intent.isExpense,
      categoryId: categoryId,
      categoryName: categoryName,
      accountId: accountId,
      accountName: accountName,
      occurredAtMs: intent.occurredAtMs ?? nowMs,
      note: intent.note ?? intent.rawText.trim(),
      confidence: confidence,
      hintMessage: hint,
    );

    _append(AssistantMessage(
      id: _uuid.v4(),
      isUser: false,
      text: hasAmount ? '我听成这样，对一下再记：' : '金额没认准，帮我补一下再记：',
      createdAtMs: nowMs,
      cardKind: AssistantCardKind.txDraft,
      drafts: <TxDraftItem>[draft],
      source: intent.source,
    ));
  }

  void _appendTransferMessage(
    ParsedIntent intent, {
    required List<AccountModel> accounts,
    required AssistantDefaults defaults,
    required int nowMs,
  }) {
    // 规则层最多认出被提到的那个账户。转账要两个，缺的那个槽位空着，
    // 让用户在卡片上把另一半点上 —— 绝不默认「第一个账户」，那会把钱
    // 记到用户没想过的账上。
    AccountModel? byId(String? id) => id == null
        ? null
        : accounts.where((AccountModel a) => a.id == id).firstOrNull;
    // 解析器已经分好方向了（「从 A 转 500 到 B」两端都能认）；
    // 旧式「还花呗 800」只有一端，落进 target 槽位。
    final AccountModel? mentionedFrom = byId(intent.accountId);
    final AccountModel? mentionedTo = byId(intent.targetAccountId);
    // 转出侧例外：用户明确设过默认支付账户时，用那个当转出方是合理的
    // （他平时就是从这里付钱）。没设过仍然留空。
    final AccountModel? defaultAccount =
        _validDefaultAccount(defaults, accounts);

    // 解析器认出的来源优先于默认账户：用户说了「从招行转」，那就是从招行。
    final AccountModel? from = mentionedFrom ?? defaultAccount;
    final TransferDraft draft = TransferDraft(
      draftId: _uuid.v4(),
      amountCents: intent.amountCents ?? 0,
      fromAccountId: from?.id,
      fromAccountName: from?.name,
      toAccountId: mentionedTo?.id,
      toAccountName: mentionedTo?.name,
      occurredAtMs: intent.occurredAtMs ?? nowMs,
      note: intent.note ?? intent.rawText.trim(),
      confidence:
          intent.hasAmount ? ConfidenceLevel.medium : ConfidenceLevel.low,
      hintMessage: intent.hasAmount ? '补上缺的那个账户' : '金额和账户都要补一下',
    );

    _append(AssistantMessage(
      id: _uuid.v4(),
      isUser: false,
      text: '是转账吧？两个账户都确认一下：',
      createdAtMs: nowMs,
      cardKind: AssistantCardKind.transfer,
      transfer: draft,
      source: intent.source,
    ));
  }

  // ── 查账卡 ───────────────────────────────────────────────────────────

  Future<void> _appendQueryMessage(ParsedIntent intent,
      {required int nowMs}) async {
    final LedgerScopeSelection selection = ref.read(activeLedgerScopeProvider);
    final AssistantQueryService service = AssistantQueryService(
      transactions: ref.read(transactionDaoProvider),
      categories: ref.read(categoryDaoProvider),
      accounts: ref.read(accountDaoProvider),
      nowMs: nowMs,
    );
    final QuerySummary summary = await service.queryByIntent(
      intent,
      scope: selection.scope,
      projectId: selection.effectiveProjectId,
    );
    _append(AssistantMessage(
      id: _uuid.v4(),
      isUser: false,
      text: summary.count == 0
          ? '这段里没查到符合条件的流水。'
          : '查到 ' + summary.count.toString() + ' 笔，合计在这里：',
      createdAtMs: nowMs,
      cardKind: AssistantCardKind.queryResult,
      query: summary,
      source: intent.source,
    ));
  }

  // ── 整理卡（二期）─────────────────────────────────────────────────────

  /// 扫最近的流水，把「可疑」的挑出来摆成一张卡。
  ///
  /// 【为什么扫完不直接改】扫描器能判断「同一天同金额两笔」，判断不了
  /// 「这是重复录入还是中午晚上各一顿」。只有用户知道，所以卡片的终点
  /// 是「逐条勾选 → 应用选中」，不是「自动清理」。
  Future<void> _appendCleaningMessage({required int nowMs}) async {
    final LedgerScopeSelection selection = ref.read(activeLedgerScopeProvider);
    final AssistantQueryService service = _service(nowMs);
    final CleaningScanResult result = await service.scanCleaning(
      scope: selection.scope,
      projectId: selection.effectiveProjectId,
    );

    // 默认勾选：缺分类/缺备注默认勾上（改错还能再改），重复项默认不勾
    // （删除不可逆）。这条规则写在 CleaningCandidate.defaultSelected 里，
    // 这里只负责收集。
    final Set<String> initial = <String>{
      for (final CleaningCandidate c in result.candidates)
        if (c.defaultSelected) c.transactionId,
    };

    _append(AssistantMessage(
      id: _uuid.v4(),
      isUser: false,
      text: result.isEmpty
          ? '翻了最近的记录，没发现要整理的。'
          : '翻出 ' + result.candidates.length.toString() + ' 条可疑的，你挑一下：',
      createdAtMs: nowMs,
      cardKind: AssistantCardKind.cleaning,
      cleaning: result,
      cleaningSelection: initial,
    ));
  }

  // ── 预算水位卡（二期）───────────────────────────────────────────────

  /// 本月预算节奏。没设预算就直接说「还没设」，绝不编一个额度出来。
  Future<void> _appendBudgetMessage({required int nowMs}) async {
    final LedgerScopeSelection selection = ref.read(activeLedgerScopeProvider);
    final DateTime now = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final String key = BudgetMonthModel.monthKeyOf(now);
    final BudgetDao dao = ref.read(budgetDaoProvider);

    final BudgetMonthModel? row = await dao.getMonth(key);
    final int limit = row?.limitCents ?? 0;
    if (limit <= 0) {
      _appendText('这个月还没设预算。设了之后，我才能告诉你「往后每天还能花多少」。');
      return;
    }
    final int spent = await dao.spentCents(
      month: key,
      scope: selection.scope,
      projectId: selection.effectiveProjectId,
    );

    final BudgetPaceData? pace = await _service(nowMs).budgetPace(
      monthKey: key,
      limitCents: limit,
      spentCents: spent,
    );
    if (pace == null) {
      _appendText('预算数据读不出来，去预算页看一眼。');
      return;
    }

    final bool over = pace.isOverBudget;
    _append(AssistantMessage(
      id: _uuid.v4(),
      isUser: false,
      text: over ? '这个月已经超了，后面得收一收。' : '按现在的节奏，后面几天要看着点花。',
      createdAtMs: nowMs,
      cardKind: AssistantCardKind.budgetPace,
      budgetPace: pace,
    ));
  }

  // ── 占比 / 对比（二期）──────────────────────────────────────────────

  /// 一句话里问「占比 / 大头 / 花在哪」给占比卡，问「比上月」给对比卡。
  ///
  /// 【两张卡分开而不是塞一张】占比回答「钱的构成」，对比回答「变化」，
  /// 挤在一张卡里会让两个不同分母的数字上下挨着摆，读者会以为能相加。
  Future<void> _appendInsightMessage(
    ParsedIntent intent, {
    required int nowMs,
  }) async {
    final LedgerScopeSelection selection = ref.read(activeLedgerScopeProvider);
    final DateTime now = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final AssistantQueryService service = _service(nowMs);
    final bool isExpense = intent.isExpense;
    final String unit = isExpense ? '支出' : '收入';

    final bool wantsCompare = _containsAny(intent.rawText, const <String>[
      '比上月',
      '比上个月',
      '比去年',
      '对比',
      '多了',
      '少了',
    ]);

    if (wantsCompare) {
      final bool yearOnYear =
          _containsAny(intent.rawText, const <String>['去年', '同比']);
      final int curStartMs =
          (yearOnYear ? DateTime(now.year) : DateTime(now.year, now.month))
              .millisecondsSinceEpoch;
      final int curEndMs = yearOnYear
          ? DateTime(now.year + 1).millisecondsSinceEpoch - 1
          : DateTime(now.year, now.month + 1).millisecondsSinceEpoch - 1;
      final int prevStartMs = (yearOnYear
              ? DateTime(now.year - 1)
              : DateTime(now.year, now.month - 1))
          .millisecondsSinceEpoch;
      final int prevEndMs = yearOnYear
          ? DateTime(now.year).millisecondsSinceEpoch - 1
          : DateTime(now.year, now.month).millisecondsSinceEpoch - 1;

      final CompareCardData data = await service.compareOf(
        title: yearOnYear ? '今年 vs 去年（' + unit + '）' : '本月 vs 上月（' + unit + '）',
        currentLabel: yearOnYear ? '今年' : '本月',
        previousLabel: yearOnYear ? '去年' : '上月',
        currentStartMs: curStartMs,
        currentEndMs: curEndMs,
        previousStartMs: prevStartMs,
        previousEndMs: prevEndMs,
        scope: selection.scope,
        projectId: selection.effectiveProjectId,
        isExpense: isExpense,
      );
      _append(AssistantMessage(
        id: _uuid.v4(),
        isUser: false,
        text: data.hasBaseline ? '两边都摆在这儿，你自己看差多少：' : '上期没有记录，只能比绝对金额：',
        createdAtMs: nowMs,
        cardKind: AssistantCardKind.compare,
        compare: data,
      ));
      return;
    }

    final ShareCardData share = await service.shareOf(
      scope: selection.scope,
      projectId: selection.effectiveProjectId,
      startMs: DateTime(now.year, now.month).millisecondsSinceEpoch,
      endMs: DateTime(now.year, now.month + 1).millisecondsSinceEpoch - 1,
      isExpense: isExpense,
    );
    _append(AssistantMessage(
      id: _uuid.v4(),
      isUser: false,
      text: share.isEmpty ? '这个月还没有' + unit + '记录。' : '这个月的' + unit + '是这么分的：',
      createdAtMs: nowMs,
      cardKind: AssistantCardKind.share,
      share: share,
    ));
  }

  // ── 二期卡片的动作 ──────────────────────────────────────────────────

  void toggleCleaning(String messageId, String transactionId) {
    final AssistantMessage? message = _find(messageId);
    if (message == null || !message.isActionable) return;
    final Set<String> next = Set<String>.of(message.cleaningSelection);
    if (!next.remove(transactionId)) next.add(transactionId);
    _patch(
      messageId,
      (AssistantMessage m) => m.copyWith(cleaningSelection: next),
    );
  }

  void toggleCleaningAll(String messageId, bool selectAll) {
    final AssistantMessage? message = _find(messageId);
    final CleaningScanResult? scan = message?.cleaning;
    if (message == null || scan == null || !message.isActionable) return;
    final Set<String> next = selectAll
        ? <String>{
            for (final CleaningCandidate c in scan.candidates) c.transactionId
          }
        : <String>{};
    _patch(
      messageId,
      (AssistantMessage m) => m.copyWith(cleaningSelection: next),
    );
  }

  void setCleaningCategory(
    String messageId,
    String transactionId,
    String categoryId,
  ) {
    final AssistantMessage? message = _find(messageId);
    if (message == null || !message.isActionable) return;
    final Map<String, String> next =
        Map<String, String>.of(message.categoryFixes);
    next[transactionId] = categoryId;
    final Set<String> selection = Set<String>.of(message.cleaningSelection)
      ..add(transactionId);
    _patch(
      messageId,
      (AssistantMessage m) => m.copyWith(
        categoryFixes: next,
        cleaningSelection: selection,
      ),
    );
  }

  Future<void> applyCleaning(String messageId) async {
    final AssistantMessage? message = _find(messageId);
    final CleaningScanResult? scan = message?.cleaning;
    if (message == null || scan == null || !message.isActionable) return;
    final List<CleaningCandidate> picked = <CleaningCandidate>[
      for (final CleaningCandidate c in scan.candidates)
        if (message.cleaningSelection.contains(c.transactionId)) c,
    ];
    if (picked.isEmpty) {
      _patch(
          messageId, (AssistantMessage m) => m.copyWith(cardNote: '先勾几条再应用'));
      return;
    }
    _patch(
      messageId,
      (AssistantMessage m) =>
          m.copyWith(cardStatus: CardActionStatus.submitting),
    );
    final CleaningApplyResult result = await AssistantCommitService(
      transactions: ref.read(transactionDaoProvider),
    ).applyCleaning(picked, categoryFix: message.categoryFixes);
    _refreshLedger();
    _patch(
      messageId,
      (AssistantMessage m) => m.copyWith(
        cardStatus: result.doneCount > 0
            ? CardActionStatus.committed
            : CardActionStatus.pending,
        cardNote: result.doneCount > 0
            ? '整理了 ' +
                result.doneCount.toString() +
                ' 条' +
                (result.failedIds.isEmpty
                    ? ''
                    : '，' + result.failedIds.length.toString() + ' 条没动')
            : (result.error ?? '没改成'),
      ),
    );
  }

  AssistantQueryService _service(int nowMs) => AssistantQueryService(
        transactions: ref.read(transactionDaoProvider),
        categories: ref.read(categoryDaoProvider),
        accounts: ref.read(accountDaoProvider),
        nowMs: nowMs,
      );

  static bool _containsAny(String text, List<String> words) {
    for (final String w in words) {
      if (text.contains(w)) return true;
    }
    return false;
  }

  // ── 卡片动作 ─────────────────────────────────────────────────────────

  Future<void> confirmDrafts(String messageId) async {
    final AssistantMessage? message = _find(messageId);
    if (message == null ||
        !message.isActionable ||
        message.cardKind != AssistantCardKind.txDraft) {
      return;
    }
    final List<TxDraftItem> ready = message.drafts
        .where((TxDraftItem d) => d.isReady)
        .toList(growable: false);
    if (ready.isEmpty) {
      _patch(
        messageId,
        (AssistantMessage m) => m.copyWith(cardNote: '还有没补全的条目，先补齐再记'),
      );
      return;
    }

    // 先切成 submitting：从这一刻起再点也进不来。这不是防手快，
    // 是防「网络/数据库慢 → 用户以为没点上 → 又点一次」。
    _patch(
      messageId,
      (AssistantMessage m) =>
          m.copyWith(cardStatus: CardActionStatus.submitting),
    );

    final CommitResult result = await AssistantCommitService(
      transactions: ref.read(transactionDaoProvider),
    ).commitDrafts(ready);

    if (result.committedIds.isEmpty) {
      _patch(
        messageId,
        (AssistantMessage m) => m.copyWith(
          cardStatus: CardActionStatus.pending,
          cardNote: '没写进去：' + (result.error ?? '未知原因'),
        ),
      );
      return;
    }

    _refreshLedger();
    final int failed = result.failedDraftIds.length;
    _patch(
      messageId,
      (AssistantMessage m) => m.copyWith(
        cardStatus: CardActionStatus.committed,
        committedIds: result.committedIds,
        cardNote: failed == 0
            ? '已入账 ' + result.committedIds.length.toString() + ' 笔'
            : '已入账 ' +
                result.committedIds.length.toString() +
                ' 笔，' +
                failed.toString() +
                ' 笔没成功',
      ),
    );
  }

  Future<void> confirmTransfer(String messageId) async {
    final AssistantMessage? message = _find(messageId);
    final TransferDraft? draft = message?.transfer;
    if (message == null ||
        draft == null ||
        !message.isActionable ||
        message.cardKind != AssistantCardKind.transfer) {
      return;
    }
    if (!draft.isReady) {
      _patch(
        messageId,
        (AssistantMessage m) =>
            m.copyWith(cardNote: draft.missingReason ?? '还差内容'),
      );
      return;
    }

    _patch(
      messageId,
      (AssistantMessage m) =>
          m.copyWith(cardStatus: CardActionStatus.submitting),
    );

    final CommitResult result = await AssistantCommitService(
      transactions: ref.read(transactionDaoProvider),
    ).commitTransfer(draft);

    if (result.committedIds.isEmpty) {
      _patch(
        messageId,
        (AssistantMessage m) => m.copyWith(
          cardStatus: CardActionStatus.pending,
          cardNote: '没转成：' + (result.error ?? '未知原因'),
        ),
      );
      return;
    }

    _refreshLedger();
    _patch(
      messageId,
      (AssistantMessage m) => m.copyWith(
        cardStatus: CardActionStatus.committed,
        committedIds: result.committedIds,
        cardNote: '已转账',
      ),
    );
  }

  Future<void> undo(String messageId) async {
    final AssistantMessage? message = _find(messageId);
    if (message == null ||
        message.cardStatus != CardActionStatus.committed ||
        message.committedIds.isEmpty) {
      return;
    }
    final int removed = await AssistantCommitService(
      transactions: ref.read(transactionDaoProvider),
    ).undo(message.committedIds);
    _refreshLedger();
    _patch(
      messageId,
      (AssistantMessage m) => m.copyWith(
        cardStatus: CardActionStatus.undone,
        committedIds: const <String>[],
        cardNote: '已撤销，删掉 ' + removed.toString() + ' 笔',
      ),
    );
  }

  void dismiss(String messageId) {
    _patch(
      messageId,
      (AssistantMessage m) =>
          m.copyWith(cardStatus: CardActionStatus.dismissed),
    );
  }

  /// 卡片里改了一条草稿（金额 / 分类 / 账户 / 备注）。
  void replaceDraft(String messageId, TxDraftItem draft) {
    final AssistantMessage? message = _find(messageId);
    if (message == null || !message.isActionable) return;
    final List<TxDraftItem> next = <TxDraftItem>[
      for (final TxDraftItem d in message.drafts)
        if (d.draftId == draft.draftId) draft else d,
    ];
    _patch(messageId, (AssistantMessage m) => m.copyWith(drafts: next));
  }

  void replaceTransfer(String messageId, TransferDraft draft) {
    final AssistantMessage? message = _find(messageId);
    if (message == null || !message.isActionable) return;
    _patch(messageId, (AssistantMessage m) => m.copyWith(transfer: draft));
  }

  // ── 内部 ─────────────────────────────────────────────────────────────

  AssistantMessage? _find(String id) {
    for (final AssistantMessage m in state.messages) {
      if (m.id == id) return m;
    }
    return null;
  }

  void _append(AssistantMessage message) {
    state = state.copyWith(
      messages: <AssistantMessage>[...state.messages, message],
    );
  }

  void _appendText(String text) {
    _append(AssistantMessage(
      id: _uuid.v4(),
      isUser: false,
      text: text,
      createdAtMs: ref.read(nowMsProvider)(),
    ));
  }

  void _patch(String id, AssistantMessage Function(AssistantMessage) update) {
    final int index =
        state.messages.indexWhere((AssistantMessage m) => m.id == id);
    if (index < 0) return;
    final List<AssistantMessage> next =
        List<AssistantMessage>.of(state.messages);
    next[index] = update(next[index]);
    state = state.copyWith(messages: next);
  }

  /// 落库之后把账本相关的 provider 都点一遍。
  ///
  /// 顺序照抄 TransactionListNotifier._afterWrite：先失效自己再 bump ——
  /// 反过来的话 invalidate 会立刻重建并读到旧的 revision，页面要等下一次
  /// 别的动作才更新。
  void _refreshLedger() {
    ref.invalidate(transactionListNotifierProvider);
    ref.read(ledgerRevisionProvider.notifier).bump();
  }

  static const String _helpText = '我能记一笔、查一段、整理账单、看预算和占比。试试这几句：'
      '「早饭 12」「这个月餐饮花了多少」「整理一下最近的重复」'
      '「这个月还剩多少预算」「这个月支出比上月多了多少」。';
}

final assistantControllerProvider =
    NotifierProvider<AssistantController, AssistantSession>(
  AssistantController.new,
);

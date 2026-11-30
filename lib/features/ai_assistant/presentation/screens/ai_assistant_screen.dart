/// 「聊聊」整页（V30 一期 / V32 加 AI 按钮）。
///
/// 【三段式】页头 → AI 按钮与结果卡 → 消息流 → 输入区。中间那段是唯一会
/// 滚动的地方，头尾固定，是因为「我刚说了什么」和「我现在要说什么」比中间
/// 的历史更重要。
///
/// 【为什么卡片状态不放在 Widget State】消息列表会随滚动回收重建，
/// 状态一旦挂在卡片自己身上，「已入账」就会复活成还能再点一次 —— 那就是重复记账。
/// 所有卡片状态都住在 AssistantMessage 里，由 controller 持有。
///
/// 【AI 分析卡是唯一的例外】它不在 AssistantMessage 里：那是记账会话的数据
/// 结构，AI 卡和账本一笔都没关系。混在一起会让 confirmDrafts / undo 这些
/// 动作必须额外判断「这条消息是不是 AI 卡」，而那判断漏写一处就是崩溃。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/utils/motion.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/empty_state_widget.dart';
import '../../../../shared/widgets/entry_fade.dart';
import '../../../../shared/widgets/page_header.dart';
import '../../../../shared/widgets/page_surface.dart';
import '../../../auto_capture/presentation/widgets/capture_draft_pool_card.dart';
import '../../../auto_capture/presentation/widgets/pending_capture_card.dart';
import '../../../budget/presentation/budget_settings_screen.dart';
import '../../../transactions/data/models/category_model.dart';
import '../../../transactions/presentation/screens/transaction_list_screen.dart';
import '../../domain/ai/ai_client.dart';
import '../../domain/ai/ai_result.dart';
import '../../domain/ai/ai_runner.dart';
import '../../domain/ai/ai_settings.dart';
import '../../domain/ai/ai_task.dart';
import '../../domain/models/assistant_message.dart';
import '../../domain/models/cleaning_candidate.dart';
import '../../domain/models/insight_card_data.dart';
import '../../domain/models/tx_draft_item.dart';
import '../../domain/models/transfer_draft.dart';
import '../controllers/assistant_controller.dart';
import '../widgets/ai_action_bar.dart';
import '../widgets/ai_insight_card.dart';
import '../../data/voice_input_channel.dart';
import '../widgets/assistant_input_bar.dart';
import '../widgets/budget_pace_card.dart';
import '../widgets/cleaning_card.dart';
import '../widgets/comparison_mini_card.dart';
import '../widgets/message_bubble.dart';
import '../widgets/query_result_card.dart';
import '../widgets/quick_action_chips.dart';
import '../widgets/share_mini_card.dart';
import '../widgets/transfer_flow_card.dart';
import '../widgets/tx_draft_card.dart';

/// 底栏浮在内容上，输入区必须自己让开这段高度，否则最后一句话永远被压住。
const double _kTabBarReserve = 64 + 14;

const List<AssistantQuickAction> _kQuickActions = <AssistantQuickAction>[
  AssistantQuickAction(
    id: 'record',
    label: '记一笔',
    prompt: '昨天午饭 28',
    icon: Icons.edit_note_rounded,
  ),
  AssistantQuickAction(
    id: 'month',
    label: '这个月支出',
    prompt: '这个月一共支出多少',
    icon: Icons.calendar_month_rounded,
  ),
  AssistantQuickAction(
    id: 'keyword',
    label: '查某个分类',
    prompt: '这个月吃饭花了多少',
    icon: Icons.search_rounded,
  ),
  AssistantQuickAction(
    id: 'clean',
    label: '整理账单',
    prompt: '帮我整理一下最近的重复',
    icon: Icons.auto_fix_high_rounded,
  ),
  AssistantQuickAction(
    id: 'budget',
    label: '预算还剩多少',
    prompt: '这个月还剩多少预算',
    icon: Icons.speed_rounded,
  ),
  AssistantQuickAction(
    id: 'insight',
    label: '钱花在哪了',
    prompt: '这个月支出占比',
    icon: Icons.donut_small_rounded,
  ),
  AssistantQuickAction(
    id: 'compare',
    label: '比上月',
    prompt: '这个月支出比上个月多了多少',
    icon: Icons.compare_arrows_rounded,
  ),
  AssistantQuickAction(
    id: 'transfer',
    label: '转账',
    prompt: '从银行卡转 500 到微信',
    icon: Icons.swap_horiz_rounded,
  ),
  AssistantQuickAction(
    id: 'income',
    label: '记收入',
    prompt: '今天工资到账 8000',
    icon: Icons.savings_rounded,
  ),
];

class AiAssistantScreen extends ConsumerStatefulWidget {
  const AiAssistantScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<AiAssistantScreen> createState() => _AiAssistantScreenState();
}

class _AiAssistantScreenState extends ConsumerState<AiAssistantScreen> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();

  /// 语音通道。挂在 State 上而不是输入栏自己建：输入栏会被语音模式
  /// 重建成横条，通道要是住在它身体里，切一次模式就换一次识别器。
  final VoiceInputChannel _voice = VoiceInputChannel();

  /// AI 分析的结果卡。四张卡是「按需查出来的视图」，不是对话历史 ——
  /// 切走再切回来不丢（IndexedStack 保活），清空会话也不清它。
  final List<_AiEntry> _aiEntries = <_AiEntry>[];

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    _voice.detach();
    super.dispose();
  }

  AiTask? get _runningTask {
    for (final _AiEntry e in _aiEntries) {
      if (e.running) return e.task;
    }
    return null;
  }

  /// 点四个按钮之一。**这是全页唯一会联网的地方**，而且只有这里。
  Future<void> _runAi(AiTask task) async {
    final AiSettings settings =
        ref.read(aiSettingsProvider).valueOrNull ?? const AiSettings();
    if (!settings.isReady) {
      AppToast.info(context, '先去设置里打开「AI 分析」并填好 key');
      return;
    }
    if (_aiEntries.any((_AiEntry e) => e.task == task && e.running)) return;

    setState(() {
      _aiEntries.removeWhere((_AiEntry e) => e.task == task);
      _aiEntries.insert(0, _AiEntry(task: task, running: true));
    });
    _scrollToEnd();

    final AiRunner runner = buildAiRunner(ref: ref, settings: settings);
    final AiRunOutcome<AiInsight> outcome = await runner.run(task);
    if (!mounted) return;
    setState(() {
      final int index = _aiEntries.indexWhere((_AiEntry e) => e.task == task);
      if (index < 0) return;
      _aiEntries[index] = _AiEntry(
        task: task,
        running: false,
        insight: outcome.isOk ? outcome.value : null,
        failure: outcome.failure,
      );
    });
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!mounted) return;
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: AppTheme.motionBase,
        curve: AppTheme.motionCurve,
      );
    });
  }

  void _send(String text) {
    _scrollToEnd();
    ref.read(assistantControllerProvider.notifier).send(text);
  }

  @override
  Widget build(BuildContext context) {
    final AssistantSession session = ref.watch(assistantControllerProvider);
    final AssistantController controller =
        ref.read(assistantControllerProvider.notifier);
    final AiSettings ai =
        ref.watch(aiSettingsProvider).valueOrNull ?? const AiSettings();

    ref.listen<AssistantSession>(assistantControllerProvider,
        (AssistantSession? prev, AssistantSession next) {
      if (prev == null || prev.messages.length != next.messages.length) {
        _scrollToEnd();
      }
      final String? notice = next.notice;
      if (notice != null && notice != prev?.notice) {
        AppToast.info(context, notice);
        controller.consumeNotice();
      }
    });

    final double reserve = widget.embedded
        ? _kTabBarReserve + MediaQuery.viewPaddingOf(context).bottom
        : 0;

    return Scaffold(
      key: const ValueKey<String>('assistant-screen'),
      appBar: widget.embedded
          ? null
          : AppBar(
              title: const Text('聊聊'),
              centerTitle: false,
            ),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            PageHeader(
              title: '聊聊',
              subtitle: '说一句话就记下，问一句就有数',
              actions: <Widget>[
                if (session.messages.isNotEmpty)
                  HeaderIconButton(
                    icon: Icons.cleaning_services_rounded,
                    tooltip: '清空会话',
                    buttonKey: const ValueKey<String>('assistant-clear'),
                    onPressed: controller.clear,
                  ),
              ],
            ),
            // 【V51 内容纸】大标题留在底纹上，标题以下整块收进一张微透的
            // 圆角纸里。改之前这一屏是「页头 + 一整块实底矩形」—— 底色一直
            // 铺到屏幕边缘，把底纹盖死，看起来像一块贴在纸上的黑卡；而首页
            // 与复盘页的内容是浮在纹理上的。四个 tab 之间切换时，两个像纸、
            // 两个像板子，这就是「视觉不统一」的来源。
            //
            // 起点放在页头下面而不是盖住页头：大标题压在纸上会被纸的边缘
            // 切一刀，34 号字的视觉重量也撑不住一圈描边。
            Expanded(
              child: PageSurface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    // 【V35 自动记账】原生捕获到一笔时，卡片从这里长出来。
                    // 位置在页头与 AI 按钮之间：它是「有件事等你决定」，
                    // 比下面那些「你想问点什么」更急，所以要在按钮上面。
                    const PendingCaptureCard(),
                    // 【阶段三】攒下来的草稿都在这里排队。放在待确认卡下面：
                    // 上面那张是「刚捕获的一笔」，这张是「之前攒的几笔」，
                    // 紧急程度递减，视觉顺序也该跟着递减。
                    const CaptureDraftPoolCard(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: AiActionBar(
                        enabled: ai.isReady,
                        runningTask: _runningTask,
                        onRun: _runAi,
                      ),
                    ),
                    // 【为什么外面套 AnimatedSize】点按钮到卡片出现是一帧之内的事，
                    // 中间那段高度（一张卡约 96–140）会瞬间把消息流往下压。压的过程
                    // 没有过渡，读起来像页面被打了一下。让这一块自己长出来，上面的
                    // 页头和按钮一动不动，下面的消息被平滑推开。
                    AnimatedSize(
                      duration: motionDuration(context, AppTheme.motionBase),
                      curve: AppTheme.motionCurve,
                      alignment: Alignment.topCenter,
                      child: _aiEntries.isEmpty
                          ? const SizedBox(width: double.infinity)
                          : Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  for (final _AiEntry entry in _aiEntries)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: AiInsightCard(
                                        task: entry.task,
                                        status: entry.running
                                            ? AiCardStatus.running
                                            : (entry.insight == null
                                                ? AiCardStatus.failed
                                                : AiCardStatus.done),
                                        insight: entry.insight,
                                        failure: entry.failure,
                                        onRetry: entry.running
                                            ? null
                                            : () => _runAi(entry.task),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                    ),
                    Expanded(
                      child: session.messages.isEmpty
                          ? _EmptyState(
                              actions: _kQuickActions,
                              onTap: (AssistantQuickAction a) =>
                                  _send(a.prompt),
                            )
                          : ListView.separated(
                              key: const ValueKey<String>('assistant-list'),
                              controller: _scroll,
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                              itemCount: session.messages.length,
                              separatorBuilder: (BuildContext _, int __) =>
                                  const SizedBox(height: 12),
                              // 【只让最后一条入场】整列表都挂 EntryFade 时，往下
                              // 翻历史每建一项都会再演一次，读起来像页面在抖；而且
                              // EntryFade 超过第 6 项就跳过，新消息刚好落在第 7 条
                              // 之后就永远不动。这里把 enabled 收紧成「是不是最后
                              // 一条」，index 恒为 0（不递延）—— 新消息一定淡入，
                              // 老消息一动不动。
                              itemBuilder: (BuildContext context, int index) =>
                                  EntryFade(
                                index: 0,
                                slide: 0.04,
                                enabled: index == session.messages.length - 1 &&
                                    !reduceMotion(context),
                                child: _MessageTile(
                                    message: session.messages[index]),
                              ),
                            ),
                    ),
                    // 【V51】输入栏不再自己刷一层底色：它现在住在纸里，纸就是底色。
                    // 原来这一层 surfaceBase 是「黑色矩形框」的第二层来源 —— 页底刷
                    // 一次、输入栏再刷一次，两层叠起来把底纹盖得干干净净。
                    AssistantInputBar(
                      controller: _input,
                      busy: session.busy,
                      onSend: _send,
                      voice: _voice,
                    ),
                    if (reserve > 0) SizedBox(height: reserve),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.actions, required this.onTap});

  final List<AssistantQuickAction> actions;
  final ValueChanged<AssistantQuickAction> onTap;

  @override
  Widget build(BuildContext context) {
    // 【为什么外面要套 LayoutBuilder + ConstrainedBox】
    // 这块内容总高约 300（空态一段 + 八颗胶囊三行），而屏高 700 往上。
    // 原来的写法是 ListView 顶对齐，于是胶囊下面到输入框之间空着四百多
    // 像素的一块纯色 —— 一进页面就像这张卡没加载完。给它一个「至少占满
    // 可用高度」的下限再居中，空白就变成了上下对称的留白。
    // 用 SingleChildScrollView 而不是 Center：键盘弹起或横屏时可用高度会
    // 小于 300，Center 直接溢出，滚动才是安全的。
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        return SingleChildScrollView(
          key: const ValueKey<String>('assistant-empty'),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight.isFinite
                  ? (constraints.maxHeight - 24).clamp(0, double.infinity)
                  : 0,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // 【为什么换成 EmptyStateWidget】这一段原来是手搓的：52 的圆底、
                // 0.12 的主色透明度、24 的图标、titleSmall 的标题、4 的间距。而
                // 全应用其余九个空态都走 EmptyStateWidget（76 圆底 / iconEmpty
                // 28 / 0.08 底 / titleMedium + bodySmall / 8 的间距）。单看没毛病，
                // 从「复盘」翻到「聊聊」就是一眼能看出的不整齐 —— 图标小一圈、
                // 底色重一档、标题矮一级。compact 版是给这种非整页空态用的，
                // 高度预算也对得上。
                const EmptyStateWidget(
                  icon: Icons.auto_awesome_rounded,
                  title: '说一句，账本自己动',
                  // 【为什么这句这么短】320 宽下减掉外层 32 与空态自身的
                  // 48 内边距只剩 240：22 个字的原句正好差一点点，会在
                  // 「任何流水」中间折成两行，末行只剩三个字。短到 16 字
                  // 以内，两种宽度都收得住。
                  hint: '记账、查账都在本机，不联网',
                  compact: true,
                ),
                const SizedBox(height: 6),
                // 【为什么不再每颗套一层 Wrap】原来 for 循环里给每颗胶囊各建一个
                // QuickActionChips，等于八层单元素 Wrap 叠在一起：行内间距全靠
                // 外层那个 Wrap 撑，而它只有一个孩子（宽度是整行），胶囊永远
                // 不会被挤到下一行 —— 320 宽的小屏上直接从右边切掉。这里交回
                // 给组件自己排。
                QuickActionChips(
                  actions: actions,
                  onTap: onTap,
                  alignment: WrapAlignment.center,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MessageTile extends ConsumerWidget {
  const _MessageTile({required this.message});

  final AssistantMessage message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AssistantController controller =
        ref.read(assistantControllerProvider.notifier);
    final Widget? card = _cardOf(context, controller);
    return Column(
      crossAxisAlignment:
          message.isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: <Widget>[
        MessageBubble(text: message.text, isUser: message.isUser),
        if (card != null) ...<Widget>[
          const SizedBox(height: 8),
          card,
        ],
      ],
    );
  }

  Widget? _cardOf(BuildContext context, AssistantController controller) {
    switch (message.cardKind) {
      case null:
        return null;
      case AssistantCardKind.txDraft:
        return TxDraftCard(
          messageId: message.id,
          drafts: message.drafts,
          status: message.cardStatus,
          note: message.cardNote,
          committedIds: message.committedIds,
          onEdit: (TxDraftItem draft) => showDraftEditor(
            context,
            draft: draft,
            onChanged: (TxDraftItem next) =>
                controller.replaceDraft(message.id, next),
          ),
          onConfirm: () => controller.confirmDrafts(message.id),
          onCancel: () => controller.dismiss(message.id),
          onUndo: () => controller.undo(message.id),
        );
      case AssistantCardKind.transfer:
        final TransferDraft? draft = message.transfer;
        if (draft == null) return null;
        return TransferFlowCard(
          messageId: message.id,
          draft: draft,
          status: message.cardStatus,
          note: message.cardNote,
          onEdit: (TransferDraft next) =>
              controller.replaceTransfer(message.id, next),
          onConfirm: () => controller.confirmTransfer(message.id),
          onCancel: () => controller.dismiss(message.id),
          onUndo: () => controller.undo(message.id),
        );
      case AssistantCardKind.queryResult:
        final QuerySummary? summary = message.query;
        if (summary == null) return null;
        return QueryResultCard(
          messageId: message.id,
          summary: summary,
          onOpenAll: () => TransactionListScreen.push(context),
        );
      case AssistantCardKind.cleaning:
        final CleaningScanResult? scan = message.cleaning;
        if (scan == null) return null;
        return CleaningCard(
          messageId: message.id,
          result: scan,
          status: message.cardStatus,
          selection: message.cleaningSelection,
          categoryFixes: message.categoryFixes,
          note: message.cardNote,
          onToggle: (String id) => controller.toggleCleaning(message.id, id),
          onToggleAll: (bool selectAll) =>
              controller.toggleCleaningAll(message.id, selectAll),
          onPickCategory:
              (CleaningCandidate candidate, CategoryModel category) =>
                  controller.setCleaningCategory(
            message.id,
            candidate.transactionId,
            category.id,
          ),
          onApply: () => controller.applyCleaning(message.id),
          onCancel: () => controller.dismiss(message.id),
        );
      case AssistantCardKind.budgetPace:
        final BudgetPaceData? data = message.budgetPace;
        if (data == null) return null;
        return BudgetPaceCard(
          messageId: message.id,
          data: data,
          onOpenBudget: () => BudgetSettingsScreen.push(context),
        );
      case AssistantCardKind.share:
        final ShareCardData? data = message.share;
        if (data == null) return null;
        return ShareMiniCard(messageId: message.id, data: data);
      case AssistantCardKind.compare:
        final CompareCardData? data = message.compare;
        if (data == null) return null;
        return CompareMiniCard(messageId: message.id, data: data);
    }
  }
}

/// 一张 AI 结果卡的本地状态。
class _AiEntry {
  const _AiEntry({
    required this.task,
    required this.running,
    this.insight,
    this.failure,
  });

  final AiTask task;
  final bool running;
  final AiInsight? insight;
  final AiFailure? failure;
}

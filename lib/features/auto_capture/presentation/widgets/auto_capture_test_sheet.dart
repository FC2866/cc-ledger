import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../domain/models/capture_candidate.dart';
import '../../domain/services/auto_capture_engine.dart';
import '../providers/auto_capture_providers.dart';

/// 打开「模拟捕获测试」底部弹层。
///
/// 【为什么需要这个入口】真实触发要在前台支付 App 里花一笔真钱 —— 测一次
/// 成本一块，还要等商家出账单。整条链（解析 → 去重 → 悬浮框 → 落库）
/// 其实只有第一环依赖外部，所以把它换成一段用户可编辑的文本，剩下的
/// 全部照跑。这也是唯一能在模拟器上验证的办法。
Future<void> showAutoCaptureTestSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (BuildContext ctx) => const _AutoCaptureTestSheet(),
  );
}

/// 三句预置的样本文案。
///
/// 【为什么是这三句】覆盖最容易出错的三类：符号金额、元字金额、
/// 收款方向。写得像真的一样有用 —— 解析器认的就是这些真实排版。
const List<String> _samples = <String>[
  '微信支付 支付成功 ￥28.50 收款方：楼下便利店',
  '支付宝 付款成功 12.00元 商户：地铁',
  '微信支付 收款到账 ￥200.00 来自：小李',
];

class _AutoCaptureTestSheet extends ConsumerStatefulWidget {
  const _AutoCaptureTestSheet();

  @override
  ConsumerState<_AutoCaptureTestSheet> createState() =>
      _AutoCaptureTestSheetState();
}

class _AutoCaptureTestSheetState extends ConsumerState<_AutoCaptureTestSheet> {
  final TextEditingController _text =
      TextEditingController(text: _samples.first);
  bool _running = false;
  String? _result;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final String raw = _text.text.trim();
    if (raw.isEmpty || _running) return;
    setState(() {
      _running = true;
      _result = null;
    });
    final AutoCaptureOutcome outcome =
        await ref.read(autoCaptureControllerProvider).simulate(raw);
    if (!mounted) return;
    setState(() {
      _running = false;
      _result = _describe(outcome);
    });
    if (outcome.draft != null && !outcome.isDuplicate) {
      // 悬浮框可能因为没权限而没弹出来，但卡片一定在。
      Navigator.of(context).maybePop();
    }
  }

  String _describe(AutoCaptureOutcome outcome) {
    final CaptureDraft? draft = outcome.draft;
    if (draft == null) {
      final String? reason = outcome.reason;
      return (reason == null || reason.isEmpty)
          ? '没认出金额（这段文字里没有可识别的金额）'
          : reason;
    }
    if (outcome.isDuplicate) {
      return '这一笔刚捕获过（${Money.formatCents(draft.amountCents)} 元），冷却窗口里不重复问';
    }
    final StringBuffer buf = StringBuffer()
      ..write(draft.isExpense ? '支出 ' : '收入 ')
      ..write('¥${Money.formatCents(draft.amountCents)}');
    if ((draft.categoryName ?? '').isNotEmpty) {
      buf.write(' · ${draft.categoryName!}');
    }
    if ((draft.accountName ?? '').isNotEmpty) {
      buf.write(' · ${draft.accountName!}');
    }
    if ((draft.platformLabel ?? '').isNotEmpty) {
      buf.write(' · ${draft.platformLabel!}');
    }
    // 【为什么要把「待核」写进结果】试跑时用户看不到池子里的行，
    // 只看到一句「支出 ¥149.00 · 购物」，会以为这一笔已经干净落库了。
    // 待核原因写在这里，才知道待会儿还得回去补分类。
    final String? reason = draft.pendingReason;
    if (draft.needsReview && (reason ?? '').isNotEmpty) {
      buf.write(' · 待核：$reason');
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool dark = theme.brightness == Brightness.dark;
    return Padding(
      // 键盘弹起时整块上移，否则输入框会被盖住（320dp 窄屏尤其明显）。
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Container(
        decoration: AppTheme.sheetDecoration(scheme),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  '模拟捕获',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: AppTheme.fontSizeCardTitle,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '把支付页上的那几行文字粘进来，走一遍真实链路',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: AppTheme.fontSizeLabel,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (int i = 0; i < _samples.length; i++)
                      ActionChip(
                        key: ValueKey<String>('auto-capture-sample-$i'),
                        // 【为什么文案这么短】三颗胶囊挤在一行：中文标签
                        // 一旦超过 8 个字，390 宽下第三颗就会被右边缘裁掉
                        // 半颗（Wrap 没换行是因为它按 dry layout 判定放得下）。
                        // 意思靠顺序和样本本身表达，标签只负责区分。
                        label: Text(
                          i == 0 ? '符号金额' : (i == 1 ? '元字金额' : '收款'),
                        ),
                        onPressed: () => setState(() {
                          _text.text = _samples[i];
                          _result = null;
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey<String>('auto-capture-test-input'),
                  controller: _text,
                  minLines: 2,
                  maxLines: 4,
                  style: theme.textTheme.bodyMedium,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: AppTheme.insetFill(scheme,
                        darkAlpha: dark ? 0.5 : 0.35),
                    hintText: '例如：微信支付 支付成功 ￥28.50 收款方：楼下便利店',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusField),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                if (_result != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                    decoration: AppTheme.insetDecoration(
                      scheme,
                      radius: AppTheme.radiusField,
                      darkAlpha: 0.45,
                    ),
                    child: Text(
                      _result!,
                      key: const ValueKey<String>('auto-capture-test-result'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: AppTheme.fontSizeLabel + 1,
                        height: 1.35,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                FilledButton(
                  key: const ValueKey<String>('auto-capture-test-run'),
                  onPressed: _running ? null : _run,
                  child: Text(_running ? '跑一遍…' : '跑一遍'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

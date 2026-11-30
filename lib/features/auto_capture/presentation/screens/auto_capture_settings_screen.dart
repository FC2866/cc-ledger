import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../../../../shared/widgets/settings_group_card.dart';
import '../../data/capture_channel.dart';
import '../../domain/auto_capture_settings.dart';
import '../providers/auto_capture_providers.dart';
import '../widgets/auto_capture_test_sheet.dart';

/// 自动记账的详细设置（V36）。
///
/// 【为什么从设置主页搬出来】这一页要回答三件互相独立的事：给不给系统权限、
/// 悬浮框要不要开、整条链跑不跑得通。三件事都不常用，却各自要占一行 + 一段
/// 说明 —— 摊在设置主页里，它就变成了全页最长的一组，把「每天要改的」
/// 往后挤了一屏。主页只留一行入口，状态写在右边；细节在这里展开。
///
/// 【为什么这一页还要盯生命周期】无障碍开关在系统设置里，用户按返回键回到
/// 本页时它不会重建 —— 没有 [didChangeAppLifecycleState] 这一步，用户会看到
/// 「我明明开了，这里还说没开」。主页时代是这样，搬进来之后更明显：这页就是
/// 用来核对状态的。
class AutoCaptureSettingsScreen extends ConsumerStatefulWidget {
  const AutoCaptureSettingsScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const AutoCaptureSettingsScreen(),
      ),
    );
  }

  @override
  ConsumerState<AutoCaptureSettingsScreen> createState() =>
      _AutoCaptureSettingsScreenState();
}

class _AutoCaptureSettingsScreenState
    extends ConsumerState<AutoCaptureSettingsScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(capturePermissionProvider);
      // 体检里的数字也全在原生侧，回来时一起重取。
      ref.invalidate(captureDiagnosticsProvider);
    }
  }

  Future<void> _toggle(bool enabled) async {
    await ref.read(autoCaptureSettingsProvider.notifier).setEnabled(enabled);
    if (!mounted) return;
    ref.invalidate(capturePermissionProvider);
    if (!enabled) return;
    final CapturePermissionState perm =
        await ref.read(capturePermissionProvider.future);
    if (!mounted) return;
    if (!perm.canCapture) {
      AppToast.info(context, '还需在系统设置里开启无障碍服务');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    final bool enabled = ref.watch(autoCaptureEnabledProvider);
    final AsyncValue<CapturePermissionState> perm =
        ref.watch(capturePermissionProvider);
    final CapturePermissionState? state = perm.valueOrNull;
    final bool supported = state?.supported ?? false;
    final bool canCapture = state?.canCapture ?? false;
    final bool overlayGranted = state?.overlayGranted ?? false;

    return Scaffold(
      key: const ValueKey<String>('auto-capture-settings-screen'),
      appBar: const LedgerAppBar(
        title: '自动记账',
        subtitle: '权限、悬浮框与试跑',
      ),
      body: ListView(
        key: const ValueKey<String>('auto-capture-settings-body'),
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 40),
        children: <Widget>[
          const SettingsSectionHeader(
            title: '总开关',
            subtitle: '关掉之后，系统的无障碍服务即使还开着也不再上报',
            subtitleGap: 6,
          ),
          SettingsGroupCard(
            children: <Widget>[
              SwitchListTile.adaptive(
                key: const ValueKey<String>('settings-auto-capture-toggle'),
                secondary: const SettingsIconTile(
                  Icons.auto_awesome_outlined,
                  SettingsTileTint.orange,
                ),
                title: const Text('自动记账'),
                // 【V51：两颗开关并成一颗】原来下面还有一颗「只记微信 /
                // 支付宝的付款」，和这颗说的是同一件事的两半 —— 一颗决定
                // 「听不听」，一颗决定「听谁的」，任意一颗关掉都什么都不记。
                // 用户看到的是两个都能关、关了效果一样的开关，其中一个还默认
                // 是关的（他在设置主页拨开了总开关，却什么都没发生）。
                //
                // 现在只留一颗：开着 = 只认微信与支付宝的付款页，转账、红包、
                // 收款码也不算消费；关着 = 一条都不采。范围收窄写进副标题，
                // 用户不需要再做第二次决定。
                subtitle: Text(
                  supported
                      ? '只认微信和支付宝的付款页，转账、红包不算消费'
                      : '这台设备不支持（需要 Android 无障碍服务）',
                ),
                value: enabled,
                onChanged: supported ? _toggle : null,
              ),
            ],
          ),
          const SettingsSectionHeader(
            title: '系统权限',
            subtitle: '两个权限各管一件事：一个读文字，一个浮卡片。少任何一个都走不完整',
            subtitleGap: 6,
          ),
          SettingsGroupCard(
            children: <Widget>[
              ListTile(
                key: const ValueKey<String>(
                  'settings-auto-capture-accessibility',
                ),
                leading: const SettingsIconTile(
                  Icons.visibility_outlined,
                  SettingsTileTint.blue,
                ),
                title: const Text('无障碍服务'),
                subtitle: Text(_accessibilityHint(state, enabled: enabled)),
                trailing: _StatusValue(
                  valueKey: 'settings-auto-capture-accessibility-value',
                  text: canCapture ? '已开启' : '去开启',
                  // 已经就绪时不再挂箭头：这一行点了也没事可做，
                  // 箭头会让用户以为里面还有一层设置。
                  showChevron: !canCapture,
                  tone: canCapture ? SettingsTileTint.green : null,
                ),
                onTap: () async {
                  await ref
                      .read(captureChannelProvider)
                      .openAccessibilitySettings();
                },
              ),
              ListTile(
                key: const ValueKey<String>('settings-auto-capture-overlay'),
                leading: const SettingsIconTile(
                  Icons.picture_in_picture_alt_outlined,
                  SettingsTileTint.purple,
                ),
                title: const Text('悬浮确认框'),
                subtitle: Text(
                  overlayGranted
                      ? '可以在别人页面上浮出「记一笔」小卡片'
                      : '没这个权限就只能回到 App 里看待确认卡片',
                ),
                trailing: _StatusValue(
                  valueKey: 'settings-auto-capture-overlay-value',
                  text: overlayGranted ? '已允许' : '去允许',
                  showChevron: !overlayGranted,
                  tone: overlayGranted ? SettingsTileTint.green : null,
                ),
                onTap: () async {
                  await ref.read(captureChannelProvider).openOverlaySettings();
                },
              ),
            ],
          ),
          const SettingsSectionHeader(
            title: '试跑',
            subtitle: '不用真花一笔钱，也能把解析 → 去重 → 落库整条链跑一遍',
            subtitleGap: 6,
          ),
          SettingsGroupCard(
            children: <Widget>[
              ListTile(
                key: const ValueKey<String>('settings-auto-capture-test'),
                leading: const SettingsIconTile(
                  Icons.science_outlined,
                  SettingsTileTint.teal,
                ),
                title: const Text('模拟捕获测试'),
                subtitle: const Text('粘一段支付文案，走一遍解析、去重与落库'),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () => showAutoCaptureTestSheet(context),
              ),
            ],
          ),
          const SettingsSectionHeader(
            title: '诊断',
            subtitle: '真付过一笔却没反应时，先看这三行 —— 它说的是「卡在哪一环」，不是「有没有开」',
            subtitleGap: 6,
          ),
          const SettingsGroupCard(
            children: <Widget>[_DiagnosticsGroup()],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              '不截屏、不上传、不读聊天内容：只取当前页面上的金额与商户文字，'
              '在本地解析完就丢掉。关掉总开关后服务立刻停止上报，'
              '系统设置里的无障碍开关可以随时单独关掉。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 无障碍那一行的三态说明。
  ///
  /// 【为什么未开总开关时要说这句】这一页把权限行常驻展示了（不再随开关
  /// 折叠），好处是用户一进来就能看到要配哪两样；代价是懂行的人会先去点
  /// 系统设置，回来发现什么都没发生。所以未开启时先讲清楚顺序。
  static String _accessibilityHint(
    CapturePermissionState? state, {
    required bool enabled,
  }) {
    if (state?.canCapture ?? false) {
      return '已开启，正在读付款页的金额文字';
    }
    if (!enabled) {
      return '先在上一组打开总开关，再来这里放行';
    }
    if (state?.serviceEnabled ?? false) {
      return '开关已拨，服务还没连上；再点一下重试';
    }
    return '未开启。系统设置 → 无障碍 → CC记账';
  }
}

/// 行右侧的「当前值」。
///
/// 【为什么不复用一个全局组件】设置主页里那个是私有类；为了这一页把它提成
/// 共享件要改主页十几处调用点，而两处的样式其实只有一行字 + 一个细箭头。
/// 复制这二十行比动一个稳定页面的十几处调用安全。
class _StatusValue extends StatelessWidget {
  const _StatusValue({
    required this.valueKey,
    required this.text,
    this.showChevron = true,
    this.tone,
  });

  final String valueKey;
  final String text;
  final bool showChevron;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color color = tone ?? theme.colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (text.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 132),
            child: Text(
              text,
              key: ValueKey<String>(valueKey),
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: color,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        if (showChevron) ...<Widget>[
          const SizedBox(width: 4),
          Icon(Icons.chevron_right_rounded, size: 18, color: color),
        ],
      ],
    );
  }
}

/// 「诊断」组：真付过一笔却没反应时，直接回答卡在哪一环。
///
/// 【为什么不是再放几个开关】开关已经在上面了，它们回答「该开的开了没」。
/// 这一组回答的是另一个问题：「开了，然后呢」。原生侧把最近一次采样时间、
/// 最近一次下发悬浮框的结果与理由都记在偏好里，这里一次性读回来 ——
/// 没有这一组，"有记录但没弹窗"只能在源码里猜。
class _DiagnosticsGroup extends ConsumerWidget {
  const _DiagnosticsGroup();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final AsyncValue<CaptureDiagnostics> async =
        ref.watch(captureDiagnosticsProvider);
    final CaptureDiagnostics? data = async.valueOrNull;
    final CaptureOverlayResult? notice =
        ref.watch(captureOverlayNoticeProvider);

    final int nowMs = DateTime.now().millisecondsSinceEpoch;
    final int lastEmitAt = data?.lastEmitAtMs ?? 0;
    final int lastShowAt = data?.lastShowAtMs ?? 0;
    final int lastOverlayAt = data?.lastOverlayAtMs ?? 0;
    final bool lastOverlayOk = data?.lastOverlayOk ?? false;
    final String lastOverlayReason = data?.lastOverlayReason ?? '';
    final int pending = data?.pendingCount ?? 0;
    // 【为什么要自己画分隔线】SettingsGroupCard 只在它的直接子节点之间插线，
    // 这一组是一个整体（四行共用一个读取时机），所以要按同一套 hairline 自己补。
    final Color? line = AppTheme.hairlineBorder(scheme).color;

    Widget gap() => line == null
        ? const SizedBox.shrink()
        : Divider(height: 1, thickness: 1, color: line);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ListTile(
          key: const ValueKey<String>('settings-auto-capture-diag-emit'),
          leading: const SettingsIconTile(
            Icons.sensors_outlined,
            SettingsTileTint.blue,
          ),
          title: const Text('采样'),
          // 【为什么副标题放原文而不是再报一次时间】右侧已经是「3 分钟前」了，
          // 再说一遍时间是浪费这一行。放当时采到的那段文字，用户一眼能认出
          // 「那次是不是我这一笔」，也能看出采到的是不是一堆没用的界面文字。
          subtitle: Text(
            lastEmitAt == 0
                ? '还没采到过任何一屏文字。开关开着却停在这一行，多半是服务没连上'
                : _snippet(data?.lastEmitText ?? ''),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: _StatusValue(
            valueKey: 'settings-auto-capture-diag-emit-value',
            text: lastEmitAt == 0 ? '没有' : _ago(nowMs, lastEmitAt),
            showChevron: false,
            tone: lastEmitAt == 0 ? null : SettingsTileTint.green,
          ),
        ),
        gap(),
        ListTile(
          key: const ValueKey<String>('settings-auto-capture-diag-overlay'),
          leading: const SettingsIconTile(
            Icons.notifications_active_outlined,
            SettingsTileTint.purple,
          ),
          title: const Text('悬浮框'),
          subtitle: Text(
            _overlayHint(
              notice: notice,
              lastShowAt: lastShowAt,
              lastOverlayAt: lastOverlayAt,
              lastOverlayOk: lastOverlayOk,
              lastOverlayReason: lastOverlayReason,
              nowMs: nowMs,
            ),
          ),
          trailing: _StatusValue(
            valueKey: 'settings-auto-capture-diag-overlay-value',
            text: lastShowAt == 0 ? '没弹过' : _ago(nowMs, lastShowAt),
            showChevron: false,
            tone: lastShowAt == 0 ? null : SettingsTileTint.green,
          ),
        ),
        gap(),
        ListTile(
          key: const ValueKey<String>('settings-auto-capture-diag-pending'),
          leading: const SettingsIconTile(
            Icons.inbox_outlined,
            SettingsTileTint.orange,
          ),
          title: const Text('积压待取'),
          subtitle: const Text(
            '关着界面时采到、还没送进 App 的那几条。回到 App 会自动取',
          ),
          trailing: _StatusValue(
            valueKey: 'settings-auto-capture-diag-pending-value',
            text: '${pending} 条',
            showChevron: false,
            tone: pending > 0 ? SettingsTileTint.orange : null,
          ),
        ),
        gap(),
        if (data != null && data.attempts.isNotEmpty)
          ListTile(
            key: const ValueKey<String>('settings-auto-capture-diag-attempts'),
            leading: const SettingsIconTile(
              Icons.history_rounded,
              SettingsTileTint.blue,
            ),
            title: const Text('最近几次下发'),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (final CaptureOverlayAttempt attempt
                    in data.attempts.take(3))
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      attempt.label,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: AppTheme.fontSizeLabel,
                        color: attempt.ok
                            ? scheme.onSurfaceVariant
                            : scheme.onSurface,
                      ),
                    ),
                  ),
              ],
            ),
            onTap: null,
          ),
        const _TryOverlayTile(),
        ListTile(
          key: const ValueKey<String>('settings-auto-capture-diag-refresh'),
          leading: const SettingsIconTile(
            Icons.refresh_rounded,
            SettingsTileTint.teal,
          ),
          title: const Text('重新读一次'),
          subtitle: Text(
            async.isLoading ? '正在读…' : '刚向原生侧重新问过，不是缓存',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          trailing: const Icon(Icons.chevron_right_rounded, size: 20),
          onTap: () {
            ref.invalidate(captureDiagnosticsProvider);
            ref.invalidate(capturePermissionProvider);
            ref.read(captureOverlayNoticeProvider.notifier).clear();
          },
        ),
      ],
    );
  }

  /// 悬浮框那一行的说明。三种状态分开讲，因为它们要做的事完全不同。
  static String _overlayHint({
    required CaptureOverlayResult? notice,
    required int lastShowAt,
    required int lastOverlayAt,
    required bool lastOverlayOk,
    required String lastOverlayReason,
    required int nowMs,
  }) {
    // 内存里刚才这一轮的结果最新：它比偏好里的那份更贴近眼前。
    if (notice != null && !notice.shown) {
      return '上一次没弹出来：' + notice.label;
    }
    if (lastShowAt == 0) {
      if (lastOverlayAt == 0) return '还没下发过';
      return lastOverlayOk
          ? '下发过，但没在窗口上画出来'
          : '没弹出来：' + _reasonLabel(lastOverlayReason);
    }
    return '最近一次弹出来 ' + _ago(nowMs, lastShowAt);
  }

  static String _reasonLabel(String reason) {
    return CaptureOverlayResult(
      shown: false,
      reason: reason.isEmpty ? null : reason,
    ).label;
  }

  /// 把采到的那段文字压成一行：换行变空格、连续空白合一、过长截断。 */
  static String _snippet(String raw) {
    final String flat = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.isEmpty) return '采到了，但这一屏没有可读文字';
    if (flat.length <= 60) return flat;
    return flat.substring(0, 60) + '…';
  }

  /// 「多久以前」。只做粗粒度：这一栏要回答「刚才那笔到底到没到」，
  /// 精确到秒只会让用户停下来算。
  static String _ago(int nowMs, int thenMs) {
    final int diff = nowMs - thenMs;
    if (diff < 0 || diff < 60 * 1000) return '刚刚';
    if (diff < 60 * 60 * 1000) return '${diff ~/ 60000} 分钟前';
    if (diff < 24 * 60 * 60 * 1000) return '${diff ~/ 3600000} 小时前';
    return '${diff ~/ 86400000} 天前';
  }
}

/// 「试弹一张卡」：不花钱也能验证悬浮窗到底能不能画出来。
///
/// 【为什么这一行比看数字有用】诊断里那三个时间戳回答的是「过去发生过什么」。
/// 用户真正想知道的是「现在这一秒行不行」。点一下，弹出来就是行，
/// 没弹出来就把理由当场说出来 —— 不用再猜一次。
class _TryOverlayTile extends ConsumerStatefulWidget {
  const _TryOverlayTile();

  @override
  ConsumerState<_TryOverlayTile> createState() => _TryOverlayTileState();
}

class _TryOverlayTileState extends ConsumerState<_TryOverlayTile> {
  bool _busy = false;

  Future<void> _run() async {
    if (_busy) return;
    setState(() => _busy = true);
    final CaptureOverlayResult result;
    try {
      result = await ref.read(captureChannelProvider).showOverlay(
            amountCents: 1750,
            isExpense: true,
            categoryName: '餐饮',
            accountName: '微信钱包',
            note: '这一张是试弹，不会记账',
            token: 'diagnostic-probe',
          );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    ref.read(captureOverlayNoticeProvider.notifier).report(result);
    ref.invalidate(captureDiagnosticsProvider);
    if (result.shown) {
      AppToast.success(context, '弹出来了：屏幕下半部那张卡片');
    } else {
      AppToast.info(context, '还是没弹出来：' + result.label);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      key: const ValueKey<String>('settings-auto-capture-diag-probe'),
      leading: const SettingsIconTile(
        Icons.bubble_chart_outlined,
        SettingsTileTint.orange,
      ),
      title: const Text('试弹一张卡'),
      subtitle: Text(
        _busy ? '正在弹…' : '不花钱也能验证：现在就往屏幕上弹一张 ¥17.50 的测试卡',
      ),
      trailing: const Icon(Icons.chevron_right_rounded, size: 20),
      onTap: _busy ? null : _run,
    );
  }
}

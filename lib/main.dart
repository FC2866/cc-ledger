import 'package:flutter/material.dart';
// 系统栏配色（状态栏 / 导航栏）：见 MaterialApp.builder 里那层 AnnotatedRegion。
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app_entry_gate.dart';
import 'app/config/app_theme.dart';
import 'app/glass_effect_provider.dart';
import 'app/reduce_motion_provider.dart';
import 'app/theme_mode_provider.dart';
import 'core/backup/backup_providers.dart';
import 'core/database/app_database.dart';
import 'core/network/secure_key_value_store.dart';
import 'features/analytics/domain/analytics_prefs.dart';
import 'features/auto_capture/presentation/providers/auto_capture_providers.dart';
import 'features/analytics/presentation/providers/analytics_prefs_store.dart';
import 'app/home_shell.dart';
import 'features/transactions/presentation/providers/recurring_due_sync.dart';
import 'shared/utils/motion.dart';
import 'shared/widgets/ledger_backdrop.dart';
import 'shared/widgets/theme_reveal.dart';

/// 程序入口。
///
/// 初始化数据库连接 + 挂载 Riverpod，首页直接进 Dashboard。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppDatabase.instance.open();
  // 【V22 / L16】复盘页口径在启动时读一次盘。
  //
  // 为什么放在 runApp 之前而不是做成 AsyncNotifier：那五个口径被十几处
  // 同步 ref.watch 当普通值用，异步化会让每处都多一层 .valueOrNull，
  // 而且第一帧一定先按默认值画一次再跳 —— 用户会看见「月」闪成「年」。
  // 读一次盘大概几十毫秒，这段时间本来也在等数据库。
  final AnalyticsPrefs prefs = await AnalyticsPrefsStore(
    FlutterSecureKeyValueStore(),
  ).load();
  // 冷启动时首屏动效要先等原生启动图退场（见 app_entry_gate.dart）。
  // 放在 runApp 之前：post-frame callback 会在首帧 rasterize 之后触发，
  // 从这里开始计时才是「用户真正开始看见画面」的那一刻。热启动不会重跑
  // main()，所以从后台切回来不会多等这 600ms。
  AppEntryGate.holdForSplash();
  runApp(
    ProviderScope(
      overrides: <Override>[
        analyticsPrefsProvider.overrideWithValue(prefs),
      ],
      child: const LedgerApp(),
    ),
  );
}

class LedgerApp extends ConsumerWidget {
  const LedgerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 读外观偏好。首帧还在从 SecureStorage 读盘时是 loading，
    // valueOrNull 给 null，于是先按「跟随系统」渲染 —— 这也是默认值，
    // 读盘完成后如果用户设过浅色/深色，MaterialApp 会立刻重建换主题。
    final ThemeMode themeMode =
        ref.watch(themeModeProvider).valueOrNull ?? ThemeMode.system;
    // 【V14 / P2-5】应用内「减少动效」覆盖值。null = 跟随系统，
    // 挂在 MaterialApp 外面一层，整棵树里任何一个 reduceMotion(context)
    // 都能读到它，不必逐个组件传参。
    final bool? reduceOverride =
        ref.watch(reduceMotionOverrideProvider).valueOrNull;
    // 【V23 / P7】「减弱透明效果」。默认关（玻璃生效）；用户打开后，
    // 底栏、toast、浮层顶沿一律退回实底，形状不变。
    //
    // 挂在 MaterialApp 外面而不是逐个组件读 provider：AppToast 是纯静态
    // 函数、底栏是无状态组件，为了一个 bool 把它们全改成 Consumer 不划算，
    // 而这件事本来就是整棵树的视觉模式 —— 与 ReduceMotionScope 同一性质。
    final bool reduceTransparency =
        ref.watch(reduceTransparencyProvider).valueOrNull ?? false;

    return ReduceMotionScope(
      overrideValue: reduceOverride,
      child: GlassScope(
        enabled: !reduceTransparency,
        // 首屏动效的起跑闸门。挂在 MaterialApp 外面：它要给首页、复盘页、
        // 记账页所有数值与图表共用，而这三处不在同一棵路由子树里。
        child: AppEntryScope(
          gate: AppEntryGate.gate,
          child: MaterialApp(
            title: '记账',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            // 用户可以在设置里选「跟随系统 / 浅色 / 深色」，选择存在
            // SecureStorage 里（见 theme_mode_provider.dart）。默认跟随系统：
            // 没表过态的人按设备走，是唯一不冒犯人的默认。
            themeMode: themeMode,
            // 日期选择器中文化（指令 21）。
            //
            // 只写 locale 是不够的：showDatePicker 内部的月份名、星期缩写、
            // 「取消/确定」全部来自 MaterialLocalizations，而它默认只装了英文。
            // 三个 delegate 缺一不可 —— Cupertino 那套负责 iOS 风格的文本选择
            // 菜单，少了它长按输入框会跳英文。
            localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: const <Locale>[Locale('zh', 'CN'), Locale('en')],
            // 锁中文：这个 App 的文案全是中文，跟随系统语言只会在英文系统上
            // 得到「中文界面 + 英文日期」的杂交体。
            locale: const Locale('zh', 'CN'),
            // 【系统栏】四个 tab 页都不用 AppBar（页头是列表里可滚走的一行），
            // 所以 AppBarTheme.systemOverlayStyle 在这几页根本不生效 ——
            // 白天模式下顶部会露出一条系统默认的灰带，深色图标压在灰带上。
            // 在 builder 里统一包一层 AnnotatedRegion，让所有页面（含 push 出来
            // 的记账页、弹层）都拿同一套状态栏配色：透明底 + 按亮度反色的图标。
            builder: (BuildContext context, Widget? child) {
              final bool dark = Theme.of(context).brightness == Brightness.dark;
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: (dark
                        ? SystemUiOverlayStyle.light
                        : SystemUiOverlayStyle.dark)
                    .copyWith(
                  statusBarColor: Colors.transparent,
                  // 导航栏要跟底纹最底下那一档同色。取 scheme.surface
                  // 会在页尾露出一条比底纹浅一截的带子。
                  systemNavigationBarColor: AppTheme.backdropBottom(
                    Theme.of(context).brightness,
                  ),
                  systemNavigationBarIconBrightness:
                      dark ? Brightness.light : Brightness.dark,
                ),
                // 【主题转场（V30）】旧主题整帧 → 挖一个从手指位置变大的圆 →
                // 新主题在圆内。必须在 LedgerBackdrop 外面：要遮住的是「整块
                // 画面的亮度突变」，底纹本身也是那一下突变的一部分，漏掉它
                // 圆外就会先变暗再被盖上，等于没修。
                child: ThemeRevealHost(
                  // 【底纹图层（V28）】整页背景从这里接管。theme 里
                  // scaffoldBackgroundColor 已经改成 transparent，各页
                  // Scaffold 不再自己刷一层底色 —— 否则会把底纹整个盖死。
                  child: LedgerBackdrop.wrap(
                    dark: dark,
                    child: child ?? const SizedBox.shrink(),
                  ),
                ),
              );
            },
            home: const _AppShell(),
          ),
        ),
      ),
    );
  }
}

/// 应用外壳：只为把「退到后台」这个信号交给自动备份调度器（指令 15）。
///
/// 用 [ConsumerStatefulWidget] 而不是在 main() 里挂 observer：调度器活在
/// Riverpod 容器里，需要 ref；而 [WidgetsBindingObserver] 必须有生命周期
/// 对得上 dispose 的对象。两者都要，所以放在一个 State 上。
///
/// 这里只处理 paused：inactive 会在下拉通知栏、切输入法时疯狂触发，
/// detached 时 Dart 侧随时可能已经停了，两者都不是「用户要走了」。
class _AppShell extends ConsumerStatefulWidget {
  const _AppShell();

  @override
  ConsumerState<_AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<_AppShell>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 读一次，把调度器建起来：它自己要监听账目版本号，
    // 没人读它就不会存在，自动备份也就永远不会触发。
    ref.read(autoBackupSchedulerProvider);
    // 自动记账的通道回调同理：这个 Provider 被读一次就把
    // setMethodCallHandler 装好，dispose 时自己摘。原生上报的候选
    // 与悬浮框按钮都要靠它才进得来。
    ref.read(autoCaptureLinkProvider);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    ref.read(autoBackupSchedulerProvider).notifyLifecycle(state);
    // V5 三③：回到前台就查一次周期到期。
    //
    // 原来只有首页横幅的 initState 会铺草稿 —— 可首页是常驻的，
    // 用户切出去一整天再切回来，横幅不会重建，草稿就一直不生成。
    // resumed 是唯一可靠的「他真的回来了」信号（paused 见上面的说明）。
    // 节流在 provider 里：一分钟内多次 resumed 只查一次。
    if (state == AppLifecycleState.resumed) {
      ref.read(recurringDueSyncProvider).maybeSync().ignore();
      // 回前台再推一次开关并补取积压候选。
      //
      // 【为什么不能只在 initState 推一次】用户可能在系统设置里把无障碍
      // 重开、或者原生进程被系统杀掉后重建 —— 那时 SharedPreferences 里
      // 那份开关可能还是旧的。而付款往往就发生在他刚回到 App 之后不久，
      // 一次不同步就是一次静默漏记。
      ref.read(autoCaptureLinkProvider).syncNow().ignore();
    }
  }

  @override
  // 【V15】首页不再是「唯一的页」—— 四个 tab 平级，壳在 home_shell.dart。
  Widget build(BuildContext context) => const HomeShell();
}

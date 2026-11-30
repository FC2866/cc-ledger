import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
// 系统栏配色：MaterialApp 的 builder 与 AppBarTheme 都要用它。
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

/// 全局主题（指令 21：Gemini 风格深色重构）。
///
/// 这一版和指令 16 那版的根本区别：**分层不再靠描边，靠色阶**。
///
/// 指令 16 用 1px 描边在深色里替代阴影，问题是描边一多，界面就变成
/// 一堆方格拼起来的表格。Gemini 的做法相反 —— 相邻两层的亮度差本身就
/// 是边界，边界越少，越像一整块被照亮的表面。
///
/// 记账场景的三个硬约束没变：
/// 1. **金额必须等宽对齐** —— 数字用 tabular figures。
/// 2. **大字号键盘区可读** —— 「3 秒极速记账」不允许省字号。
/// 3. **深色不是反色** —— 底色最暗、卡片略亮、弹层更亮，三级足够。
class AppTheme {
  const AppTheme._();

  // ---------------------------------------------------------------- 品牌色
  //
  // 【V15 换血】上一版是雾蓝 #A8C7FA —— 在深色底上它确实"不刺眼"，
  // 代价是所有主作用色（FAB、选中态、进度条、勾选）都退成了背景的一部分，
  // 整屏找不到一个"可以按"的东西。用户的原话是「看不出变化」「好简陋」。
  //
  // 这一版照 openGym 的做法：强调色必须是**高饱和亮色 + 纯黑字**。
  // 亮色块压在 #0E0E10 上自带重量，黑字在亮块上对比 9:1 —— 一眼就知道
  // 那是一块"按下去会发生事"的表面，而不是又一个灰卡片。
  //
  // 为什么是橙不是绿：收入绿 #34C77B 在这个 App 里是**语义色**（进账），
  // 强调色一旦也是绿，"记一笔"按钮和"+1200 收入"就分不开了。
  // 橙和支出的红 #FF453A 在色相与明度上都拉开，不会误读成"警告"。

  /// 主作用色 / 选中态 / CTA 填充。深色底上的亮橙。
  static const Color brandAccent = Color(0xFFFF9F0A);

  /// 强调色按下态：同色相压暗一档，手指压住时有"按实了"的反馈。
  static const Color brandAccentPressed = Color(0xFFE08A00);

  /// 副色：与 [brandAccent] 组成高亮渐变，用在抽屉头部与选中胶囊。
  static const Color brandSecondary = Color(0xFF8E8CF0);

  /// 强调色上的文字色：**纯黑**，不是白字。
  /// 白字压在 #FF9F0A 上只有 2.1:1，黑字有 9.4:1。
  static const Color onBrand = Color(0xFF000000);

  // ---------------------------------------------------------------- 字号层级
  //
  // 【V15】之前全应用只有 headlineMedium(28) 与 titleSmall(14) 两级在用，
  // 中间没有过渡，一屏里所有数字都挤在 20~28 这一档，读者只能靠数字长度
  // 猜谁更重要。openGym 是 34 / 17 / 12 的三级跳，每一级差 2 倍上下，
  // 一眼就分得清「这是页标题」「这是卡标题」「这是标签」。
  //
  // 只加三个常量、不重写整个 textTheme：现有页面大量引用 textTheme 的
  // 具名样式（bodyMedium / labelSmall …），整体换挡会把 40 多个页面的
  // 排版一起推翻；这里给"新的三档"一个入口，旧的地方照旧。

  /// 页标题：34，w800。openGym 的 34px 极粗大标题。
  static const double fontSizePageTitle = 34;

  /// 页副标题 / 卡片说明：13。
  static const double fontSizePageSubtitle = 13;

  /// 卡片主数字：26，w800。比旧的主数字再大一档。
  static const double fontSizeMetric = 26;

  /// 卡片标题：17，w700。
  static const double fontSizeCardTitle = 17;

  /// 小标签：12。
  static const double fontSizeLabel = 12;

  // ------------------------------------------------------------ 深色专用色阶
  //
  // 【V13 中性化】以前这一套是「深空冷暗」——蓝通道比红通道高 6~14 阶，
  // 整屏泛蓝，卡片边缘看着发紫。现在换成三通道几乎相等的**中性灰**，
  // 蓝偏收到 +2：
  //
  //   _darkBase        #0E0E10  页面底
  //   _darkSurface     #1C1C1E  卡片容器
  //   _darkRaised      #2C2C2E  卡片高一级 / 键盘按键 / 弹窗
  //   _darkKeyPressed  #3A3A3C  按下态
  //   _darkOutline     #333336  极少数必须分隔的地方（列表分隔线）
  //
  // 顺带修掉一个真问题：旧阶里卡片到「高一级」只差 9 阶（#1E2026 → #23262F），
  // 一屏上卡片和键盘键几乎同色；新阶差 16 阶，层级第一次看得出来。
  static const Color _darkBase = Color(0xFF0E0E10);
  static const Color _darkSurface = Color(0xFF1C1C1E);
  static const Color _darkRaised = Color(0xFF2C2C2E);
  static const Color _darkKeyPressed = Color(0xFF3A3A3C);
  static const Color _darkOutline = Color(0xFF333336);

  // ------------------------------------------------------------ 浅色专用色阶
  //
  // 第三批 C1：浅色以前只有页面底一个手写值，其余全交给
  // ColorScheme.fromSeed 现算 —— 结果是「深色是设计过的，浅色是算出来的」。
  // 最直接的后果是 surfaceContainerHighest 在浅色下比页面**暗**、
  // 在深色下比页面**亮**，同一句
  // `surfaceContainerHighest.withValues(alpha: 0.3)` 两种模式语义相反，
  // 十几处各写一遍就成了「深色好看、浅色一片糊」。
  //
  // 照深色的五级补一套，语义对齐：
  //   _lightBase     #EFF2F8  页面底
  //   _lightSurface  #FFFFFF  卡片容器
  //   _lightRaised   #E9EDF5  高一级 / 键盘按键 / 内嵌槽
  //   _lightPressed  #E3E8F2  按下态 / 最高一级
  //   _lightOutline  #DBE1EE  极少数必须分隔的地方
  //
  // 【V28 / 白天质感】五级之间差 6~16 阶。改之前是 4~9 阶，白卡压在
  // #F6F7FA 上只差 9 阶 —— 一屏十几张白卡平铺，眼睛读不出「哪张在上面」，
  // 只能靠一条 1px hairline 硬撑，整页像印刷品的出血版。
  // 现在页面底压到 #EFF2F8（到白 16 阶），卡片依旧是纯白：分层由亮度差
  // 自己说完，hairline 退回它的本分（只做极浅的分隔），投影改用双层
  // （见 liftShadow）—— 近处一道贴地细影交代「离页底多高」，远处一团
  // 扩散影交代「这块比周围大」，这是白卡能有厚度感的唯一来源。
  //
  // 深色仍靠亮度差分边界，浅色靠「白卡 + 双层投影 + 一条极淡 hairline」。
  static const Color _lightBase = Color(0xFFEFF2F8);
  static const Color _lightSurface = Color(0xFFFFFFFF);
  static const Color _lightRaised = Color(0xFFE9EDF5);
  static const Color _lightPressed = Color(0xFFE3E8F2);
  static const Color _lightOutline = Color(0xFFDBE1EE);

  // ---------------------------------------------------------------- 间距规范
  //
  // 8 的倍数做节奏、4 做半档。之前每个文件各写各的（14/10/6/2 混着来），
  // 同一种「卡片内边距」在四个页面是四个数，看起来像随手摆的。
  //
  // 只收敛结构性间距（卡片内边距、列表行高、区块之间），胶囊内部的
  // 视觉微调（比如图标与文字之间 4px）不必强行对齐 —— 那种 1px 差异
  // 在 4pt 体系里反而是对的。

  /// 区块之间的标准间距。
  static const double spaceBlock = 16;

  /// 复盘页这类「一屏里若干段」的组间留白。
  ///
  /// 以前每段之间一律 18、标题到内容只有 8 —— 十八和八差得不够，
  /// 眼睛会把标题读成上一段的尾巴。22 / 10 这组数让「段」先立起来，
  /// 再让「段内的标题与内容」粘在一起。
  static const double spaceSection = 22;

  /// 段内：小标题与它下面那块内容的距离。
  static const double spaceTight = 10;

  /// 卡片内边距。
  static const EdgeInsets cardPadding = EdgeInsets.all(16);

  /// 列表行内边距（上下 12 保证点击靶 ≥ 48）。
  static const EdgeInsets rowPadding =
      EdgeInsets.symmetric(horizontal: 16, vertical: 12);

  // ---------------------------------------------------------------- 圆角规范
  //
  // 【V13 收敛】以前是 20~28 的「大气泡」语言：卡片 24、弹窗 28、输入 16。
  // 24 的卡片在 360 宽屏上两个角各吃掉 1/15 屏宽，卡片看起来比内容还大，
  // 一屏能读到的信息也少。
  //
  // 现在收敛到「纸片」语言，四档：
  //
  //   radiusSmall   8   小件（角标、进度条、29×29 图标块）
  //   radiusField  12   控件（输入框、按钮、胶囊以外的可点块）
  //   radiusCard   14   卡片 / 大容器
  //   radiusDialog 22   弹窗 / 底部弹层
  //
  // 四档之间只差 2~8，读起来是一套，不是四个各自为政的数。
  // Chip 仍然是胶囊（999 = 完全圆头），这条不变。

  /// 小件：角标、进度条、图标块。
  static const double radiusSmall = 8;

  /// 控件：输入框、按钮、列表项。
  static const double radiusField = 12;

  /// 卡片 / 大容器。
  static const double radiusCard = 14;

  /// 弹窗 / 底部弹层。
  static const double radiusDialog = 22;

  /// 胶囊。
  static const double radiusPill = 999;

  // ---------------------------------------------------------------- 图标档位
  //
  // 改之前全应用有 18/20/16/15/14/13/17/19/22 九个尺寸同时在用，同一个语义
  // 位置（比如「按钮里的图标」）在五个文件里是五个数。收敛成三档：
  //
  //   iconXs 14  Chip / 胶囊内的小图标（含箭头、状态点这类附属符号）
  //   iconSm 18  行内图标、按钮内图标、Toast、顶栏文字按钮
  //   iconMd 20  图标圆底（列表项左侧 40×40 底衬）、顶栏纯图标动作
  //   iconLg 24  弹层标题、选择器大格、键盘功能键
  //
  // 四档之外只剩两种特例，都写在用到它的地方并注明理由：
  // 选中勾 10（塞进 15×15 圆点里）、空态大图标 28（见下面的 iconEmpty）。
  //
  // 为什么是四档而不是三档：13~15 这批全部落在「Chip 内小图标」这一个语义
  // 位置上（项目状态胶囊、模板 pill、账户胶囊、同步日志行）。硬把它们拉到
  // 18 会让这些本来很紧凑的组件整体变松一圈 —— 档位是给人用的，不是给
  // 「数字越少越好」用的。
  static const double iconXs = 14;
  static const double iconSm = 18;
  static const double iconMd = 20;
  static const double iconLg = 24;

  /// 空态大图标。
  ///
  /// 76 的圆底里放 24 会显得空，放 34 又会顶到圆边上；28 是这块圆底的
  /// 视觉重心。以前这个数字是 26/34 两个值散落在 EmptyStateWidget 里，
  /// 于是「空态图标多大」这件事有两份答案 —— 收成一档，两种密度都读它。
  static const double iconEmpty = 28;

  // ---------------------------------------------------------------- 动效规范
  //
  // 记账是高频重复操作（一天三五笔），动效必须按「第三遍还嫌不嫌慢」来定，
  // 而不是按「第一次看见够不够惊艳」。所以三档都在 240ms 以内，且只用
  // 有限帧动画 —— 列表里挂一个无限循环的动画，测试里的 pumpAndSettle
  // 会永远等不到静止帧。

  /// 按压、选中、图标切换这类「手指还停在屏幕上」的反馈。
  static const Duration motionFast = Duration(milliseconds: 120);

  /// 列表项入场、数值切换、进度条补间。
  static const Duration motionBase = Duration(milliseconds: 200);

  /// 页面转场、抽屉开合。
  static const Duration motionPage = Duration(milliseconds: 240);

  /// 金额数字滚动（A2）。
  ///
  /// 【为什么是 900ms 而不是 260ms】260ms 是「已经知道结果、只需要一点
  /// 反馈」的时长 —— 它适合列表行的状态变化、适合点了按钮之后的确认。
  /// 但首页概览卡上的结余不是反馈，它是**开场**：一屏三个数，用户打开
  /// App 第一眼看的就是它们，滚得快等于没滚。实测 260ms 在 30fps 录屏里
  /// 只占 7 帧，人眼来不及建立「这个数在长」的印象，只看到它闪了一下。
  /// 900ms 有 27 帧，数字一位一位往上走，才读得出「在数」。
  static const Duration motionRoll = Duration(milliseconds: 900);

  /// 图表从基线长出来（A3 / 第三批热力图入场）。
  ///
  /// 柱高变化是**结构性**的，不是状态反馈，所以要比 200ms 长得多；
  /// 200ms 内长完像「闪了一下」，420ms 才看得出「它在长」。
  /// 只在页面首帧跑一次，不进循环，不参与列表项。
  static const Duration motionChart = Duration(milliseconds: 420);

  /// 图表「长满」的时长 —— 环图与柱图从 0 扫到全比例用这一档。
  ///
  /// 【为什么不复用 motionChart】420ms 适合棒图那种「几根柱子一起抬起来」，
  /// 因为它们同时到达就结束了；但环图是**沿圆周扫一圈**，同样的 420ms
  /// 摊到 360° 上是 857°/秒，视觉上是一道闪过去的光，看不出「在填」。
  /// 900ms 降到 400°/秒，才是一段可以看着走完的过程。
  ///
  /// 与 [motionRoll] 同值不是巧合：首页上「结余在数」和「环图在长」
  /// 常常同时发生，两条时间轴同长时读起来是一件事。
  static const Duration motionGrow = Duration(milliseconds: 900);

  /// 冷启动时首屏动效的延迟起跑时间。
  ///
  /// 【为什么要有这一档】Android 的启动窗口（launch window）在 Flutter
  /// 首帧画完之后才退场，退场本身还有一段淡出。首屏那几个「从 0 滚到真值」
  /// 的动效如果按首帧起跑，全部发生在启动图底下 —— 观众看到的第一个画面
  /// 就是终值，等于没播。600ms 覆盖了实测的退场区间（首帧 rasterize 之后
  /// 约 400–700ms 内页面才真正露出来），短了会让滚动被切掉后半段，长了
  /// 会让人盯着一张静止的首页。
  static const Duration motionEntryDelay = Duration(milliseconds: 600);

  /// 统一缓动：起步快、收尾缓，进场不拖沓。
  static const Curve motionCurve = Curves.easeOutCubic;

  // ------------------------------------------------------- 环境动效 (V26)
  //
  // 【为什么要和上面五档分开】那五档全是「一次跑完」：按下、入场、滚数、
  // 长柱。下面这批是**常驻**的，屏上一直有东西在动。常驻动效的判据和
  // 一次性的完全不同 —— 一次性的可以抢注意力，常驻的必须能被忽略，
  // 所以时长以「秒」计、幅度以「看不出来」为准。
  //
  // 【三条铁律】
  //   一、只挂在真正看得见的页上。IndexedStack 不会关非当前页的 ticker，
  //       必须在宿主处包 TickerMode，否则首页的光带在设置页也一直跑。
  //   二、reduceMotion 开启时**静止**，不是减速 ——
  //       减速仍然每帧调度，省不了电，也会让 pumpAndSettle 挂死。
  //   三、动画只重建最内层那一块（DecoratedBox / CustomPaint），
  //       外面一律包 RepaintBoundary，禁止让 AnimatedBuilder 包住
  //       BackdropFilter —— 那等于每帧 60 次 saveLayer。

  /// 卡片扫光走完一趟（V-1 / V-5）。
  ///
  /// 900ms 是「一眼扫过去恰好错过，盯着看才注意到」的区间。压到 400ms
  /// 就变成闪光弹，拉到 2s 又像加载条。
  static const Duration motionSheen = Duration(milliseconds: 900);

  /// 底栏折射光绕行一圈（V-2）。
  ///
  /// 20s 一圈：光斑挪过整条底栏要二十秒，任何一次注视都只会看到它
  /// 「在那儿」而不是「它在动」。这是常驻动效该有的速度。
  static const Duration motionAmbient = Duration(milliseconds: 20000);

  /// 热力图「今天」呼吸一个来回（V-3）。
  ///
  /// 2.4s 一次呼吸，接近静息呼吸频率。快过 1.5s 会让人下意识跟着数拍子。
  static const Duration motionPulse = Duration(milliseconds: 2400);

  /// 情绪换色、新流水落笔（V-5 / V-6）。
  ///
  /// 600ms：比 motionRoll 长一倍多。这两处动的是**整块颜色**，
  /// 颜色变化比数字变化更容易被眼睛抓住，快了会像闪屏。
  static const Duration motionWash = Duration(milliseconds: 600);

  /// 切换白天 / 黑夜时，「新主题从手指那一点铺满整屏」的时长（V30）。
  ///
  /// 【V30.1 从 520 加到 780】第一版 520ms 用户反馈「还是有点生硬，想要更慢
  /// 更流畅」。变慢本身不是目的 —— 生硬的真正原因是**前 40% 就走完了 80%
  /// 的半径**：easeOutCubic 起步太猛，眼睛读到的是「唰一下换完，然后发愣」。
  /// 所以这次同时动了两件事：时长 520 → 780，曲线 cubic → quart（见
  /// theme_reveal.dart 的 _RevealPainter）。780 配 quart 的观感是匀速偏慢地
  /// 漫过来，而不是「冲出去再刹住」。
  ///
  /// 上限不再卡在 700：铺开是一个**遮盖**而不是交叉淡化，圆外面始终是旧的
  /// 真实画面，等久一点也不会看到脏色，只会看到圆在长。超过 900 才开始像
  /// 加载动画 —— 那是这条的下限之外。
  static const Duration motionThemeReveal = Duration(milliseconds: 780);

  /// 环形图外环流光绕完一圈（V26 / V-9）。
  ///
  /// 1.2s 是「够慢、能看清在转」与「不让人等」之间的折中：再慢会被读成
  /// 加载指示器，再快就变成一闪而过。
  static const Duration motionOrbit = Duration(milliseconds: 1200);

  /// 概览卡光带一整个周期（V-1）：8s 行走 + 4s 停。
  ///
  /// 【为什么是一次 12s 而不是每 8s 重置】重置会让光带从左侧「凭空出现」，
  /// 那是加载动画的语言。走完之后留 4s 空白，下一趟才有「又路过一次」的
  /// 意思 —— 常驻动效靠的是稀疏，不是持续。
  static const Duration motionSheenCycle = Duration(milliseconds: 12000);

  /// 往返缓动：两头都慢、中间快。
  ///
  /// 【为什么不能复用 motionCurve】easeOutCubic 是「冲出去再刹住」，
  /// 单向动效用它最精神；但呼吸、往返这类要折返的动效用它，回程会
  /// 突然一顿 —— 折返点上速度不为零，看起来像被弹回来。
  static const Curve motionCurveSoft = Curves.easeInOutSine;

  // ------------------------------------------------------------ 按压缩放三档
  //
  // 以前全应用统一 0.985 —— 在 320 宽屏上只缩 5px，按钮按下去几乎没反应。
  // 缩多少要看「这块多大」：越小的东西越该缩得明显，否则比例上看不出来。
  //
  //   卡片  0.985  一屏宽的卡缩 2% 已经很明显，再多就有「要塌」的错觉
  //   按钮  0.97   胶囊/按钮缩 3%，是「按实了」的量
  //   小钮  0.92   24~32 的小圆钮缩 8%，否则根本看不出来

  /// 整块卡片（流水行、项目卡、抽屉行）。
  static const double pressScaleCard = 0.985;

  /// 按钮与胶囊。
  static const double pressScaleButton = 0.97;

  /// 小圆钮（日期箭头、清空、图标按钮）。
  static const double pressScaleSmall = 0.92;

  /// 选中态与高亮块的双色渐变（Gemini 蓝紫，半透明）。
  ///
  /// 深浅两套分开给：深色底上 0x33 的淡蓝正好浮起来，同一个值挪到白底上
  /// 只剩一层脏灰 —— 浅色要的是「白底里透出一点蓝紫」，靠的是更低的
  /// alpha 配更实的色相，不是把深色那套原样搬过来。
  static const LinearGradient highlightGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[Color(0x33A8C7FA), Color(0x1FC6B7F5)],
  );

  static const LinearGradient _lightHighlightGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[Color(0x1F2F6BFF), Color(0x12C6B7F5)],
  );

  /// 按模式取高亮渐变。抽屉头部这类「品牌块」读这个，不要直接读常量。
  static LinearGradient highlightGradientFor(Brightness brightness) =>
      brightness == Brightness.dark
          ? highlightGradient
          : _lightHighlightGradient;

  // ------------------------------------------------------------ 玻璃与雾化 (V23)
  //
  // 【为什么单独开一节】此前全应用只有底栏一处毛玻璃，写法散落在
  // home_shell 里：色值、圆角、描边、blur 全是裸数字。玻璃一旦开始复用，
  // 「深色该多透」「描边用多粗」「sigma 取几」必须先有唯一答案，否则
  // 第二处一定是照抄第一处再各改一点，最后深浅两套对不上。
  //
  // 【三档 sigma 的来处】12 是底栏在用的值 —— 看得出下面在动、读得清
  // tab 文字。低于 6 只剩一块半透明白，高于 20 就是一整片糊。深色下
  // 对比度天然低，同样 12 会比浅色糊得更狠，所以深色调用方要降一档
  // （见 bottomBarSigma）。

  /// 小面积浮起层（toast、chip）。
  static const double blurSm = 6;

  /// 底栏、AppBar —— 沿用底栏原来的值，不动手感。
  static const double blurMd = 12;

  /// 全屏浮层。慎用，面积越大 saveLayer 越贵。
  static const double blurLg = 20;

  /// 底部雾化渐隐带的三段停顿。
  ///
  /// 三段而不是两段：0 → 0.45 之间「先慢慢起雾」，最后 55% 才压到底色。
  /// 两段线性会在中间留下一条能看见的分界，这是这类渐变最常见的翻车点。
  static const List<double> scrimStops = <double>[0.0, 0.45, 1.0];

  /// 与 [scrimStops] 对应的透明度。
  static const List<double> scrimAlphas = <double>[0.0, 0.78, 1.0];

  /// 雾化带总高：胶囊 64 + 间隙 14 + 羽化 28。
  ///
  /// 羽化那 28 是让 α 1.0 的那一档不贴着胶囊边缘 —— 贴着就会看见硬边。
  static const double scrimHeight = 106;

  /// 底栏玻璃的 sigma：深色降一档，否则深灰会糊成一片黑。
  static double glassSigma(Brightness brightness) =>
      brightness == Brightness.dark ? 8 : blurMd;

  /// 底部弹层的顶沿高光。
  ///
  /// 【为什么不给弹层做真玻璃】弹层浮在 modal barrier 之上，背后是「被压暗
  /// 三成的页面」—— 一块接近纯色的暗底。对它做 BackdropFilter 只能把均匀的
  /// 暗色再糊一遍，视觉上什么都不会变，白付一次 saveLayer（弹层面积还不小）。
  ///
  /// 真玻璃只在「底下有东西在动」的地方成立：底栏、提示条。弹层要的是
  /// 「被上方照亮、从底部推上来」的实体感，一道顶部内高光就够了 ——
  /// 与概览卡（[tintedPanelDecoration] 的 topHighlight）同一套语言。
  ///
  /// 用法：把弹层的 `color:` + `borderRadius:` 整块换成它 —— 一个 BoxDecoration
  /// 带一条极短的白顶渐变，不需要调用方改结构（不用包 Stack、不用算高度）。
  static BoxDecoration sheetDecoration(
    ColorScheme scheme, {
    double radius = radiusDialog,
  }) {
    final bool isDark = scheme.brightness == Brightness.dark;
    final Color base = surfaceRaised(scheme.brightness);
    // 深色只给 0.05：深底上的白高光一浓就变成一层雾。
    final Color top = Color.alphaBlend(
      Colors.white.withValues(alpha: isDark ? 0.05 : 0.5),
      base,
    );
    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        // 0.06 而不是固定像素：弹层高度从 200 到 700 都有，写死 56 会在
        // 矮弹层上盖掉三分之一。按比例给，长什么样都是「顶上一道窄光」。
        colors: <Color>[top, base, base],
        stops: const <double>[0, 0.06, 1],
      ),
      borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
    );
  }

  /// 玻璃材质：半透明底 + 0.5px 描边 + 大圆角。
  ///
  /// 它**不含模糊** —— 模糊必须由调用方自己包 [glassLayer]，因为 sigma
  /// 要跟着「这层盖住的是什么」调，一刀切会把深色糊死。
  static BoxDecoration glassDecoration(
    ColorScheme scheme, {
    double radius = radiusPill,
    double lightAlpha = 0.72,
    double darkAlpha = 0.60,
    Color? tint,
    Color? base,
  }) {
    final bool isDark = scheme.brightness == Brightness.dark;
    // 【base 可覆盖】默认浅色是白、深色是 _darkSurface —— 那是「浮在浅色
    // 内容上的玻璃」的合理默认。但提示条不是：浅色模式下它必须是一枚深色
    // 药丸（前景是近白的 onInverseSurface），若底仍是白，文字对比度只有
    // 1.07:1，等于看不见。调用方可以用 [base] 指定一块深底，模糊与半透照旧。
    final Color face0 = base ?? (isDark ? _darkSurface : Colors.white);
    final Color face = tint == null
        ? face0
        : Color.alphaBlend(
            tint.withValues(alpha: isDark ? 0.10 : 0.08),
            face0,
          );
    return BoxDecoration(
      color: face.withValues(alpha: isDark ? darkAlpha : lightAlpha),
      borderRadius: BorderRadius.circular(radius),
      // 【深色靠白描边】深色本来就用不着边框分层，但玻璃是浮在内容上的，
      // 一条 6% 的白边把它从背后的内容里勾出来；换成深色描边只会得到
      // 一圈脏灰。
      border: Border.all(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : scheme.outlineVariant.withValues(alpha: 0.5),
        width: 0.5,
      ),
    );
  }

  /// 把「裁剪 + 模糊」包成一层，省得每个调用点重复写 ClipRRect → BackdropFilter。
  ///
  /// [sigma] 只传 [blurSm] / [blurMd] / [blurLg] 或 [glassSigma]，
  /// 不要传裸数字 —— 裸数字是本文件之外唯一能藏下性能事故的地方。
  static Widget glassLayer({
    required Widget child,
    required double radius,
    double sigma = blurMd,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: child,
      ),
    );
  }

  /// 底部雾化渐隐带：从全透明渐变到页面底色。
  ///
  /// 颜色必须取 [ColorScheme.surface]，也就是 Scaffold 的底色。差一档，
  /// 页面底部就会露出一条「颜色不一样的带子」。
  static BoxDecoration scrimDecoration(ColorScheme scheme) => BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: scrimAlphas
              .map((double a) =>
                  backdropBottom(scheme.brightness).withValues(alpha: a))
              .toList(growable: false),
          stops: scrimStops,
        ),
      );

  static ThemeData get light => _build(Brightness.light);
  static ThemeData get dark => _build(Brightness.dark);

  /// 键盘按键的底色。CustomKeypad 直接读这两个值，
  /// 避免「主题改了键盘没跟上」这种两处各写一份的分叉。
  /// 浅色这两个值原先各自硬编码成 #F1F3F7 / #E2E6EE，与色阶表里的
  /// #F1F3F8 / #E7EAF2 各差 1~2 阶 —— 键盘压在页面内嵌槽上时，两块灰
  /// 对不上，看得出是两套调色。现在两边都读同一张表。
  static Color keypadKeyColor(Brightness brightness) =>
      brightness == Brightness.dark ? _darkRaised : _lightRaised;

  static Color keypadPressedColor(Brightness brightness) =>
      brightness == Brightness.dark ? _darkKeyPressed : _lightPressed;

  /// 深色底（页面 / 卡片 / 高一级）—— 需要自己画容器时读这里，
  /// 不要在各页面里硬编码色值。
  static Color surfaceBase(Brightness brightness) =>
      brightness == Brightness.dark ? _darkBase : _lightBase;

  static Color surfaceCard(Brightness brightness) =>
      brightness == Brightness.dark ? _darkSurface : _lightSurface;

  static Color surfaceRaised(Brightness brightness) =>
      brightness == Brightness.dark ? _darkRaised : _lightRaised;

  /// 页面内容纸的底色（V51）。
  ///
  /// 【为什么不是 surfaceBase】那张色是「一整块不透明的页」，压在底纹上会
  /// 把纹理整个盖死 —— 这正是 V51 之前「聊聊」「设置」两页看起来像一块
  /// 黑矩形的原因。这里给的是同一张纸，但只留 72%（深）/ 84%（浅）的不透明
  /// 度：底纹那三层（斜纹 0.026、网点 0.034、顶部光晕）从纸下面透出来，
  /// 退远看只是「这块有材质」，凑近才看得见纹路 —— 再多就和正文抢注意力。
  ///
  /// 【为什么浅色底取纯白而不是 _lightBase】浅色页底是 #FAF8FF（带一点紫），
  /// 纸半透明叠在底纹上时，两层带色相的白会互相加深，看起来像脏了一块。
  /// 纯白半透明才是最中性的「一层纸」。
  ///
  /// [translucent] 为 false 时（用户开了「实底背景」）退回不透明的实底，
  /// 与其余玻璃件同一语义。
  static Color pageSurfaceFill(
    ColorScheme scheme, {
    bool translucent = true,
  }) {
    final bool isDark = scheme.brightness == Brightness.dark;
    final Color base = isDark ? _darkBase : Colors.white;
    if (!translucent) return base;
    return base.withValues(alpha: isDark ? 0.72 : 0.84);
  }

  // ------------------------------------------------------------ 双模式色板
  //
  // 为什么这三个要收进主题，而不是各页面自己判断：
  // 深色是手写色阶（页面最暗、卡片亮一级、弹层更亮），浅色是从种子色
  // 推出来的（页面 #FAF8FF、卡片更亮、highest 反而更暗）。同一句
  // 「surfaceContainerHighest.withValues(alpha: 0.3)」在两种模式下
  // 语义是相反的 —— 深色下是「比页面亮」，浅色下是「比页面暗」。
  // 十几处各写一遍的结果就是：深色好看，浅色一片糊。

  /// 收入绿。
  ///
  /// #1F9D55 在白底上对比度约 3.9:1，小字号不达标；深色底上又偏闷。
  /// 分两档：深色用提亮版，浅色用压暗版，两边都过 4.5:1。
  static Color incomeColor(Brightness brightness) =>
      brightness == Brightness.dark
          ? const Color(0xFF34C77B)
          : const Color(0xFF0F7A3D);

  /// 分层卡片面（摘要卡、账户卡、项目卡、对比卡这类「一整块内容」）。
  ///
  /// 深色：比页面亮一级的色阶，无描边 —— 1px 灰边在 #0F1115 上会画成表格线。
  /// 浅色：#FAF8FF 的页面和白卡片只差 5 阶，纯靠亮度差根本分不开，
  /// 所以浅色下给白面 + 一层极轻的投影 + 一条 hairline，三件一起才立得住。
  /// [topSheen] 打开后，深色下这块面会带一层从顶部往下渐隐的白光。
  /// 首页摘要卡、账户净资产卡、项目总览卡这类「一屏最重的一块」用得上；
  /// 列表里的普通卡片不加 —— 每张卡都发光等于都没发光。
  /// [radius] 默认取 [radiusCard]：以前默认是 18，而主题里的卡片形状是
  /// 24，于是「默认卡片」和「主题卡片」是两条半径 —— 同一屏里摘要卡 24、
  /// 对比卡 18，圆角对不齐也说不清谁对。列表里的小卡显式传 16 即可。
  /// 浅色卡片的「双层投影」。
  ///
  /// 一层 blur 2 / y1 的贴地细影，一层 blur 18 / y6 的扩散影。单层投影
  /// 无论调多大都只有一种「软」，看起来像卡后面糊了一团雾；两层叠起来才
  /// 有「既贴地又抬起来」的物理感 —— 这是白天模式唯一能凭空做出深度的东西。
  ///
  /// 色相取 #202A3A（冷蓝灰）而不是纯黑：纯黑投影压在浅蓝页底上会发脏，
  /// 冷调灰影与页面底同族，只降亮度不改色相。
  ///
  /// 深色模式返回空：深色靠亮度差分边界，任何投影在 #0E0E10 上都是黑的。
  static List<BoxShadow> liftShadow(Brightness brightness, {double lift = 1}) {
    if (brightness == Brightness.dark) return const <BoxShadow>[];
    return <BoxShadow>[
      BoxShadow(
        color: const Color(0xFF202A3A).withValues(alpha: 0.06 * lift),
        blurRadius: 2,
        offset: const Offset(0, 1),
      ),
      BoxShadow(
        color: const Color(0xFF202A3A).withValues(alpha: 0.07 * lift),
        blurRadius: 18,
        offset: Offset(0, 6 * lift),
      ),
    ];
  }

  static BoxDecoration panelDecoration(
    ColorScheme scheme, {
    double radius = radiusCard,
    Color? color,
    bool topSheen = false,
  }) {
    final bool isDark = scheme.brightness == Brightness.dark;
    final Color fill = color ??
        (isDark
            ? scheme.surfaceContainerHighest.withValues(alpha: 0.35)
            : Colors.white);

    // 【顶部内高光】只在深色下给。
    //
    // 深色的卡片是「比页面亮一级的纯色块」，一块纯色压在 #0F1115 上像贴纸：
    // 没有光源方向，边缘也就没有厚度。在顶部叠一层 6% 的白、到 60% 高度
    // 收干净，它才像一块被上方照亮的实体 —— 这就是「内高光」的全部作用，
    // 不能再重，重了就成了渐变色卡。
    //
    // 浅色不给：白卡上叠白光看不见，反而会把 hairline 和投影衬脏。
    // 用 Color.lerp 而不是叠两层，是因为 fill 本身可能半透明（深色那档
    // α0.35），lerp 只动 RGB 不动 alpha，渐变两端透明度一致才不会透出页底。
    final bool sheen = topSheen && isDark;
    return BoxDecoration(
      color: sheen ? null : fill,
      gradient: sheen
          ? LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                Color.lerp(fill, Colors.white, 0.06)!,
                fill,
              ],
              stops: const <double>[0, 0.6],
            )
          : null,
      borderRadius: BorderRadius.circular(radius),
      border: Border.fromBorderSide(hairlineBorder(scheme, alpha: 0.5)),
      boxShadow: liftShadow(scheme.brightness),
    );
  }

  /// 带色相的「一屏最重的一块」：在一块 panel 上压一层从 [tint] 来的光。
  ///
  /// 【为什么参数是 Color 而不是业务枚举】主题不认识「资产结余是正是负」，
  /// 那是 dashboard 的判断（见 summary_tone.dart）。这里只负责一件事：
  /// 把任意一个色相柔和地铺到卡面上，且深浅两套各自算对。
  ///
  /// 【为什么深色要靠渐变、浅色只靠极低 alpha 的实色】深色底上的彩色如果
  /// 是一整块实色，会变成一块荧光贴纸 —— 它比页面亮好几档，抢掉数字。
  /// 所以深色只在顶部压一层 18% 的色相，往下 70% 收干净，底仍旧是那张
  /// 中性面：眼睛读到的是「这块被染了一点」，不是「这是一张绿卡」。
  /// 浅色反过来：白卡本来就和页面只差 5 阶，5% 的色相已经看得出方向，
  /// 再多就成了彩色卡纸。
  ///
  /// 【为什么保留 hairline 与浅色投影】色相只解释「情绪」，不解释「高度」。
  /// 抽掉边框和投影，这块面会从「浮起的一张卡」变成「墙上刷的一块色」。
  static BoxDecoration tintedPanelDecoration(
    ColorScheme scheme, {
    required Color tint,
    double radius = radiusCard,
    bool topHighlight = false,
  }) {
    final bool isDark = scheme.brightness == Brightness.dark;
    final Color base = isDark
        ? scheme.surfaceContainerHighest.withValues(alpha: 0.35)
        : Colors.white;
    // 【V23 / P6 微拟态】[topHighlight] 打开时，渐变顶端再加一层白内高光。
    //
    // 只压顶端、只压 4.5% 高 —— 一圈内阴影在深色下会变成脏灰边，而顶部
    // 一道光正是「这块被上方照亮」的唯一来源。浅色给 55%（白卡本身就白，
    // 低了看不见），深色给 6%（再高就成了渐变色卡）。
    //
    // 用 Color.alphaBlend 而不是把白光直接塞进 colors：那一段必须仍是不
    // 透明的 [base]，否则会透出页面底色，看起来像卡上破了个洞。
    final double sheenAlpha = isDark ? 0.06 : 0.55;
    Color lit(Color color) => topHighlight
        ? Color.alphaBlend(Colors.white.withValues(alpha: sheenAlpha), color)
        : color;

    final Color darkTop = Color.alphaBlend(tint.withValues(alpha: 0.18), base);
    final Color lightTop = Color.alphaBlend(tint.withValues(alpha: 0.06), base);

    // 深色：色相叠在顶部、往上淡出；浅色：整块极淡地染，顶部略深。
    final LinearGradient gradient = isDark
        ? LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: topHighlight
                ? <Color>[lit(darkTop), darkTop, base]
                : <Color>[darkTop, base],
            stops: topHighlight
                ? const <double>[0, 0.045, 0.7]
                : const <double>[0, 0.7],
          )
        : LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              lit(lightTop),
              lightTop,
              Color.alphaBlend(tint.withValues(alpha: 0.025), base),
            ],
            stops: topHighlight
                ? const <double>[0, 0.045, 1]
                : const <double>[0, 0, 1],
          );
    return BoxDecoration(
      gradient: gradient,
      borderRadius: BorderRadius.circular(radius),
      border: Border.fromBorderSide(hairlineBorder(scheme, alpha: 0.5)),
      boxShadow: liftShadow(scheme.brightness, lift: 1.15),
    );
  }

  /// 内嵌小块的底色（图标圆底、进度条槽、类型条未选中、日期头）。
  ///
  /// 和 [panelDecoration] 的分工：panel 是「浮起来的块」，inset 是「凹进去的槽」。
  /// 浅色下槽要比卡片暗一档才看得出是槽，所以取 surfaceContainerHigh；
  /// 深色下沿用原来的 highest + alpha。
  static Color insetFill(ColorScheme scheme, {double darkAlpha = 0.55}) =>
      scheme.brightness == Brightness.dark
          ? scheme.surfaceContainerHighest.withValues(alpha: darkAlpha)
          : scheme.surfaceContainerHigh;

  /// 一条「深色没有、浅色才有」的 hairline 边。
  ///
  /// 深色模式的分层全靠色阶，任何 1px 灰边在 #0F1115 上都会画成表格线；
  /// 浅色模式下白卡压在浅底上只差 5 阶，没有这条边就分不开。
  /// 页面里自己画 border 时一律读这个，别手写 `Border.all(outlineVariant)`
  /// —— 手写的那批在深色下就是一批多余的框。
  static BorderSide hairlineBorder(ColorScheme scheme, {double alpha = 0.6}) =>
      scheme.brightness == Brightness.dark
          ? BorderSide.none
          : BorderSide(
              color: scheme.outlineVariant.withValues(alpha: alpha),
              width: 1,
            );

  /// 内嵌槽的完整装饰：底色走 [insetFill]，边只有浅色才有。
  ///
  /// 用它替换「surfaceContainerHighest.withValues(alpha: …) + Border.all」
  /// 这套手写组合 —— 那套写法在深色下亮一档、浅色下暗一档，语义是反的。
  static BoxDecoration insetDecoration(
    ColorScheme scheme, {
    double radius = radiusField,
    double darkAlpha = 0.55,
    Color? color,
  }) =>
      BoxDecoration(
        color: color ?? insetFill(scheme, darkAlpha: darkAlpha),
        borderRadius: BorderRadius.circular(radius),
        border: Border.fromBorderSide(hairlineBorder(scheme)),
      );

  /// 落在弹层 / 对话框（raised 面板）上的小块底色。
  ///
  /// [insetFill] 只解决「槽压在页面底上」。弹层与对话框的底已经是
  /// surfaceRaised（深色 #23262F），而深色的 surfaceContainerHigh 也映射到
  /// 同一个值 —— 于是「面板 + 槽」在深色下是同一块颜色，未选中的胶囊只剩
  /// 文字，看截图 29/30 就是这样：一排胶囊没有底，像四个飘着的词。
  ///
  /// 两种模式都取 surfaceContainerHighest：浅色 #E7EAF2 压在 #F1F3F8 面板上
  /// 暗一档，深色 #2E323C 压在 #23262F 上亮一档 —— 方向不同，但都是「比所在
  /// 面板再离开一档」。这是唯一一处两种模式取同一个 token 的槽色。
  static Color raisedFill(ColorScheme scheme) => scheme.surfaceContainerHighest;

  /// 【V28】选中态胶囊的底。
  ///
  /// 白天原来用饱和实底 primary(#1D4ED8) + 白字，一屏能同时出现四五个
  /// 这样的蓝块（支出/收入、周/月、柱/线、总览/明细/排行），读起来像
  /// 一排亮着的开关，主次全被抹平了。改成 12% 淡底 + 主色字之后，
  /// 「这里被选中」还是读得出，但不再抢视线；真正的主按钮（确定记账）
  /// 仍然是实底 —— 全场只有它有资格。
  ///
  /// 深色不动：橙 #FF9F0A 在白字黑底上本来就是这套视觉的锚点。
  static Color chipSelectedFill(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark
          ? scheme.primary
          : scheme.primary.withValues(alpha: 0.12);

  /// 选中态胶囊的字色，与 [chipSelectedFill] 配成一对。
  static Color chipSelectedInk(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark ? scheme.onPrimary : scheme.primary;

  /// 底纹最底下一档的颜色（屏幕最底部那条）。
  ///
  /// 底部雾化带、系统导航栏都要跟它同色，否则页尾会露出一条颜色
  /// 不一样的带子。数值必须与 LedgerBackdrop 的渐变末色一致。
  static Color backdropBottom(Brightness brightness) =>
      brightness == Brightness.dark
          ? const Color(0xFF08080A)
          : const Color(0xFFE6EBF4);

  static ThemeData _build(Brightness brightness) {
    final bool isDark = brightness == Brightness.dark;
    final ColorScheme scheme = isDark ? _darkScheme : _lightScheme;

    final ThemeData themed = ThemeData(colorScheme: scheme, useMaterial3: true);

    // 深色：没有描边（BorderSide.none），分层全靠色阶。
    // 浅色：保留一条极淡的描边 —— 白卡片压在浅底上，光靠亮度差分不开。
    final BorderSide hairline = isDark
        ? BorderSide.none
        : BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.6),
            width: 1,
          );

    final RoundedRectangleBorder cardShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusCard),
      side: hairline,
    );
    final RoundedRectangleBorder dialogShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusDialog),
      side: hairline,
    );

    return themed.copyWith(
      // 【V28 / 白天质感】页面底不再是纯色，而是 [LedgerBackdrop] 那层
      // 带斜纹与网点的底纹（见 lib/shared/widgets/ledger_backdrop.dart）。
      // 底纹铺在 MaterialApp.builder 里、Navigator 之下，所以每一页的
      // Scaffold 必须让开：留 transparent，纹路才透得上来。
      // 深色同样受益 —— 原来是一块 #0E0E10 的平涂黑，现在是自上而下
      // 三段渐变 + 极淡网点。
      scaffoldBackgroundColor: Colors.transparent,
      canvasColor: Colors.transparent,
      textTheme: themed.textTheme.copyWith(
        displaySmall: themed.textTheme.displaySmall?.copyWith(
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          fontWeight: FontWeight.w600,
        ),
        headlineSmall: themed.textTheme.headlineSmall?.copyWith(
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
      appBarTheme: AppBarTheme(
        // 同样让开底纹：顶栏只负责放标题与动作，不该自带一块不透明面。
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        // 顶栏收敛（指令 21）：滚动时也不许给自己加一层色块。
        scrolledUnderElevation: 0,
        centerTitle: false,
        // 【系统栏】不写这一项时，Flutter 让 AppBar 自己按「默认浅底 + 深字」
        // 猜一次，猜的结果和我们的配色无关：白天会得到一条灰带压在页面顶上，
        // 夜里会得到黑字压黑底。这里按当前 brightness 明确写死 —— 透明状态栏，
        // 图标与底色对比反着给。
        systemOverlayStyle: isDark
            ? SystemUiOverlayStyle.light.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: backdropBottom(scheme.brightness),
                systemNavigationBarIconBrightness: Brightness.light,
              )
            : SystemUiOverlayStyle.dark.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: backdropBottom(scheme.brightness),
                systemNavigationBarIconBrightness: Brightness.dark,
              ),
      ),
      // 【页面转场】默认的 ZoomPageTransitionsBuilder 在 Android 上是
      // 「整页放大 1.0 → 1.05 再淡入」，一屏记账页面横着放大 5%，文字会
      // 有一瞬间发虚。FadeForwards 是纯位移 + 淡入（新页从右侧 8% 处滑入），
      // 没有缩放，中文小字在动画中始终清晰。
      //
      // 三个平台都给：项目目前只出 Android APK，但 Web / 桌面调试时也走
      // 同一套，免得「模拟器上好好的，真机上是另一个手感」。
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.macOS: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.fuchsia: FadeForwardsPageTransitionsBuilder(),
        },
      ),
      cardTheme: CardThemeData(
        color: isDark ? _darkSurface : scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        // 深色靠色阶，浅色靠一点点投影。
        elevation: isDark ? 0 : 1,
        shadowColor: isDark ? Colors.transparent : null,
        margin: EdgeInsets.zero,
        shape: cardShape,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: isDark ? _darkRaised : scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: isDark ? 0 : 6,
        shape: dialogShape,
        titleTextStyle: themed.textTheme.titleLarge?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
        contentTextStyle: themed.textTheme.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant,
          height: 1.5,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isDark ? _darkSurface : scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor:
            isDark ? _darkSurface : scheme.surfaceContainerLow,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(radiusDialog)),
          side: hairline,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor: isDark ? _darkRaised : scheme.inverseSurface,
        contentTextStyle: themed.textTheme.bodyMedium?.copyWith(
          color: isDark ? scheme.onSurface : scheme.onInverseSurface,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusField),
          side: hairline,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: isDark ? brandAccent : scheme.primary,
        foregroundColor: isDark ? onBrand : scheme.onPrimary,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusCard),
        ),
      ),
      // 【亚像素分隔】1px 在深色上是一条实心横杠，一屏五行就成表格。
      // 0.5 在 2x 屏上是正好一个物理像素，1x 屏会被抗锯齿成一行淡影 ——
      // 两种都读得出「这里断了」，但都不会抢。
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: isDark ? 0.5 : 0.4),
        thickness: 0.5,
        space: 0.5,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? _darkSurface : scheme.surfaceContainerLow,
        // 深色无边框：输入框靠底色比页面亮一级就够区分了。
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusField),
          borderSide: hairline,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusField),
          borderSide: hairline,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusField),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      // 【按下去底色也变】Material 默认只叠一层 overlay，在浅蓝底上几乎
      // 看不出来 —— 手指压住按钮时没有「按实了」的反馈。这里显式给一个
      // 更深的同色相，缩放之外再加一层变化。
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith<Color>(
            (Set<WidgetState> states) {
              if (states.contains(WidgetState.disabled)) {
                // 【V27 / B1】禁用态不再用「主色 × 0.38」。
                //
                // 主色 #1D4ED8 摊到 38% 透明度压在白页上，得到的是
                // #AEBEF5 一片浅蓝；而前景色同时被压到 38%，等于白字
                // 只剩 #FFFFFF 的 38% —— 浅蓝底上盖一层更浅的蓝字，
                // 实测对比度不到 1.5:1，「确定记账」四个字在读的人眼里
                // 是一块被漂白过的色块，只能靠位置猜。
                //
                // 禁用态真正要说的是「现在还按不下去」，不是「这是主按钮」。
                // 换中性底 + onSurfaceVariant 灰字：浅色 5.5:1、深色 5.2:1，
                // 字读得出来，而整条按钮仍然明显比可点状态弱。
                return isDark
                    ? _darkKeyPressed
                    : scheme.surfaceContainerHighest;
              }
              if (states.contains(WidgetState.pressed)) {
                // 【V15】按下态跟强调色同色相：旧的 #86AEE4 / #1F55D6 是
                // 雾蓝时代的残留，橙按钮按下去变蓝，整屏的色相就断了。
                return isDark ? brandAccentPressed : const Color(0xFF163FAE);
              }
              return isDark ? brandAccent : scheme.primary;
            },
          ),
          // 【前景色必须跟着底色走】只改 backgroundColor 不配 foregroundColor，
          // 按钮会保留各自变体原来的字色 —— FilledButton.tonal 的字是
          // onSecondaryContainer（近白），压在主色底上只有 1.5:1，看着像禁用。
          foregroundColor: WidgetStateProperty.resolveWith<Color>(
            (Set<WidgetState> states) {
              if (states.contains(WidgetState.disabled)) {
                // 与上面的中性底配套：字必须在底上读得清，
                // 靠「整条都灰了」表达禁用，而不是靠字也变淡。
                return scheme.onSurfaceVariant;
              }
              return isDark ? onBrand : Colors.white;
            },
          ),
        ),
      ),
      // 【V15 分段控件】M3 默认把选中段涂成 secondaryContainer（我们这里是
      // 紫 #2E2A5E）—— 一屏三段里有一段是紫的，和橙强调色打架。
      // openGym 的做法是选中段用一块中性实底（#3a3a3c）+ 白字，
      // 未选段透明 + 灰字：读的是「这里按下了」，不是「这里很彩色」。
      //
      // 【V27 / B10】浅色下未选中段不再透明。
      //
      // 卡片的底是白的，未选中段透明就等于「什么都看不见」，
      // 剩下 0.5px 的 outlineVariant 外框（#E2E6EF，几乎是白）——
      // 三段控件在浅色下看起来只有一段，用户不知道还有别的选项。
      //
      // 现在：整条控件铺一层比卡片低一档的底（浅色 surface #EFF2F8），
      // 选中段用强调色淡底 + 强调色字。深色保持原来的中性实底 ——
      // 深色底本来就和卡片分得开，不需要再提对比。
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith<Color>(
            (Set<WidgetState> states) {
              if (states.contains(WidgetState.selected)) {
                return isDark
                    ? _darkKeyPressed
                    : scheme.primary.withValues(alpha: 0.14);
              }
              return isDark ? Colors.transparent : scheme.surface;
            },
          ),
          foregroundColor: WidgetStateProperty.resolveWith<Color>(
            (Set<WidgetState> states) {
              if (states.contains(WidgetState.selected)) {
                return isDark ? scheme.onSurface : scheme.primary;
              }
              return scheme.onSurfaceVariant;
            },
          ),
          side: WidgetStatePropertyAll<BorderSide>(
            BorderSide(
              color: scheme.outlineVariant.withValues(alpha: isDark ? 0.6 : 1),
              width: isDark ? 0.5 : 1,
            ),
          ),
          // 字型必须从 themed.textTheme 派生，不能 new 一个裸 TextStyle：
          // 裸的那个 fontFamily 是 null，引擎会退回平台默认字体，
          // 测试环境里没有中文字形，三段文字全变成方块（V15 首拍就撞了）。
          textStyle: WidgetStatePropertyAll<TextStyle>(
            (themed.textTheme.labelLarge ?? const TextStyle()).copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
            ),
          ),
          // 整宽胶囊：段与段之间不留缝，外面一圈圆角由 shape 给。
          shape: WidgetStatePropertyAll<OutlinedBorder>(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            ),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: isDark ? _darkRaised : scheme.surfaceContainerLow,
        side: BorderSide.none,
        shape: const StadiumBorder(),
        // 【两档字重】胶囊里是标签不是标题，400 就够 —— 加粗留给真正的
        // 标题与主数字，胶囊跟着一起喊，层级就平了。
        labelStyle: themed.textTheme.labelLarge?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w400,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        textColor: scheme.onSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusField),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: isDark ? _darkRaised : scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: isDark ? 0 : 4,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusCard),
          side: hairline,
        ),
      ),
    );
  }

  /// 浅色 ColorScheme：手写，理由同深色那套。
  ///
  /// fromSeed 会给出一套「和谐但发灰」的色板：主色被压到 #3A6BE0 附近，
  /// 和品牌蓝 #2F6BFF 差一截；surface 系列也是它自己算的，会把刚定好的
  /// 五级色阶冲掉。这里全部写死，改色只需改一个常量。
  ///
  /// 与深色的语义一一对应（surface 是页面底、surfaceContainerLow 是卡片、
  /// surfaceContainerHigh/Raised 是内嵌槽、Highest 是按下态），
  /// 所以 `insetFill` / `panelDecoration` 这类跨模式工具方法才能只写一遍。
  static const ColorScheme _lightScheme = ColorScheme.light(
    // 【V26 白天是蓝，不是橙】白天与夜晚现在是两套观感：夜晚保持品牌橙
    // #FF9F0A（黑底上它是主角），白天换成蓝 #1D4ED8。
    //
    // 为什么白天必须是蓝：橙在 #F6F7FA 上只有 1.6:1，V15 为了能用把它压到
    // #B25E00 —— 能用了，但那个颜色是「烧焦的橙」，白天整屏偏土。
    // #1D4ED8 在白底 6.70:1、在页面底 #F6F7FA 上 6.26:1，字用纯白即可；
    // 同时它和支出红 #B3261E、收入绿 #0F7A3D 在色相上都拉得开，
    // 「蓝=操作、红=支出、绿=收入」三条语义在白天一眼分得清。
    //
    // 深浅两套不是同一个色相的明暗档，而是**两个色相**。这是刻意的：
    // 白天与夜晚要能被一眼认出是两种模式，而不是同一个皮肤调了亮度。
    primary: Color(0xFF1D4ED8),
    onPrimary: Colors.white,
    primaryContainer: Color(0xFFD8E3FF),
    onPrimaryContainer: Color(0xFF0B2E6F),
    secondary: Color(0xFF5B4FC4),
    onSecondary: Colors.white,
    secondaryContainer: Color(0xFFE6DEFF),
    onSecondaryContainer: Color(0xFF1D0B5C),
    tertiary: Color(0xFF0F7A6B),
    onTertiary: Colors.white,
    tertiaryContainer: Color(0xFFC4F0E2),
    onTertiaryContainer: Color(0xFF00201B),
    error: Color(0xFFB3261E),
    onError: Colors.white,
    errorContainer: Color(0xFFFFDAD6),
    onErrorContainer: Color(0xFF410E0B),
    surface: _lightBase,
    onSurface: Color(0xFF1A1C22),
    // #5A5F6B 在 #FFFFFF 上对比度 5.9:1，小字号达标；再浅一档（M3 默认的
    // #49454F 派生值）在浅灰底上会糊。
    onSurfaceVariant: Color(0xFF5A5F6B),
    surfaceContainerLowest: _lightSurface,
    surfaceContainerLow: _lightSurface,
    surfaceContainer: _lightRaised,
    surfaceContainerHigh: _lightRaised,
    surfaceContainerHighest: _lightPressed,
    outline: Color(0xFFB9BFCC),
    outlineVariant: _lightOutline,
    inverseSurface: Color(0xFF2E3138),
    onInverseSurface: Color(0xFFF2F3F7),
    inversePrimary: Color(0xFFA8C7FA),
    shadow: Color(0xFF000000),
    scrim: Color(0xFF000000),
  );

  /// 深色 ColorScheme：手写，不用 fromSeed。
  ///
  /// fromSeed 会给出一套「和谐但发灰」的色板，主色被压到 #9ECAFF 附近，
  /// 和指令指定的 #A8C7FA 差一截；而且它会重算 surface 系列，把刚定好的
  /// 三级色阶冲掉。这里直接写死，改色只需改一个常量。
  static const ColorScheme _darkScheme = ColorScheme.dark(
    primary: brandAccent,
    onPrimary: onBrand,
    primaryContainer: Color(0xFF4A2E00),
    onPrimaryContainer: Color(0xFFFFDCB0),
    secondary: brandSecondary,
    onSecondary: Color(0xFF0E0B2E),
    secondaryContainer: Color(0xFF2E2A5E),
    onSecondaryContainer: Color(0xFFE4E1FF),
    tertiary: Color(0xFF9FD8C8),
    onTertiary: onBrand,
    tertiaryContainer: Color(0xFF1F3D36),
    onTertiaryContainer: Color(0xFFC4F0E2),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF3B0907),
    errorContainer: Color(0xFF5C1A16),
    onErrorContainer: Color(0xFFFFDAD6),
    surface: _darkBase,
    onSurface: Color(0xFFE6E8EE),
    onSurfaceVariant: Color(0xFFA6ABB8),
    surfaceContainerLowest: Color(0xFF0A0C0F),
    surfaceContainerLow: _darkSurface,
    surfaceContainer: _darkRaised,
    surfaceContainerHigh: _darkRaised,
    surfaceContainerHighest: _darkKeyPressed,
    outline: Color(0xFF3A3F4B),
    outlineVariant: _darkOutline,
    inverseSurface: Color(0xFFE6E8EE),
    onInverseSurface: Color(0xFF15171C),
    inversePrimary: Color(0xFF3B5D8F),
    shadow: Color(0xFF000000),
    scrim: Color(0xFF000000),
  );
}

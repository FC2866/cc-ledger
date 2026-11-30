import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 页面底纹（V28）。
///
/// 【为什么不是一张图】纹理要跟屏幕同尺寸铺满，做成 PNG 就得为每个 dpi
/// 出一套，还得保证平铺时接缝看不出来、深色浅色各一张。这里用 CustomPainter
/// 画三层极淡的几何：斜细纹 + 网点 + 顶部光晕。矢量绘制没有分辨率问题，
/// 改一个参数就是另一种密度，包体也不会多出几百 KB。
///
/// 【为什么必须这么淡】底色纹理不是装饰画，它唯一的作用是让一大片纯色
/// 看上去像「有材质」，而不是「没画完的空白」。任何一层超过 4% 的不透明度，
/// 它就开始和正文抢注意力 —— 12 号灰字压在有花纹的底上会先糊成一片。
/// 【V28 二次调参】第一版给了 0.016/0.022，出图后实测几乎为零 —— 一条
/// 1.1px 宽、间距 9px 的线与屏幕像素比只有 1/8，抗锯齿再摊薄一半，
/// 实际起伏不到 1 阶亮度。现在提到 0.026/0.034（深色 0.030/0.044），
/// 仍全部落在 0.03~0.06 这个「凑近看得见、退远只感到有东西」的区间。
///
/// 【为什么不跟 reduceMotion 联动】它是静止的，没有一帧在动。抖动噪点那种
/// 「活着」的纹理确实要认动效开关，这里不做。
class LedgerBackdrop extends StatelessWidget {
  const LedgerBackdrop({super.key, required this.dark, this.intensity = 1});

  /// 深浅两套各画各的：深色用白线提亮，浅色用冷灰线压暗 —— 同一个 alpha
  /// 在两种底色上的可见度差三倍，不能共用一套参数。
  final bool dark;

  /// 强度倍率。目前只有一处用到 0.6（弹层背后的底要更安静）。
  final double intensity;

  /// 【统一入口】把底纹铺在任意子树的**底层**，由它接管整页背景。
  ///
  /// 用 Stack + Positioned.fill 而不是把底纹做成 Container 的 decoration：
  /// 底纹必须固定在视口后面。页面主体是一个整屏 ListView，跟着滚的背景
  /// 会让纹理在手指底下滑走，看起来像贴纸而不是纸。
  ///
  /// 接入点只有两处：lib/main.dart 的 MaterialApp.builder，和
  /// tools/ui_shots/capture_test.dart 的 app() —— 后者是 76 张对比图的
  /// 宿主，不跟着改，出图就和真机不是一回事了。
  static Widget wrap({
    required Widget child,
    required bool dark,
    double intensity = 1,
  }) {
    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: LedgerBackdrop(dark: dark, intensity: intensity),
        ),
        child,
      ],
    );
  }

  /// 【路由级入口】给一条路由自己补一层底纹，让它在转场期间是「实心」的。
  ///
  /// 与 [wrap] 的区别只在 fit：这里必须 passthrough，让子树的尺寸约束
  /// 原样透过去。路由的 child 是页面本体，用 loose 约束会让它按内容收缩，
  /// 整页排版会塌。
  ///
  /// 为什么路由要自己带一层：V28 之后页面底是透明的（底纹铺在
  /// MaterialApp.builder 里，只在最底层），转场时下面那条路由还在画，
  /// 透明底会把下页内容直接影印上来 —— 返回时看起来就是闪一下。
  static Widget opaqueWrap({required Widget child, required bool dark}) {
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        Positioned.fill(child: LedgerBackdrop(dark: dark)),
        child,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: _BackdropPainter(dark: dark, intensity: intensity),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter({required this.dark, required this.intensity});

  final bool dark;
  final double intensity;

  /// 斜纹的夹角与间距。45 度是「纸纤维」和「电子屏扫描线」的分界：
  /// 竖直或水平的细线读起来像没对齐的 UI 网格，45 度才像材质。
  static const double _hatchStep = 9;
  static const double _grainStep = 15;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }
    _paintBase(canvas, size);
    _paintHalo(canvas, size);
    _paintHatch(canvas, size);
    _paintGrain(canvas, size);
  }

  /// 第一层：基础纵向渐变。
  ///
  /// 上下各有 1~2 阶的深浅差，中段略亮。它单独看几乎是纯色，但它让
  /// 「顶部状态栏区」和「底部导航区」不再和正文同色 —— 一屏被自然地
  /// 分成三段，而不是一块平铺的色板。
  void _paintBase(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    final List<Color> colors = dark
        ? const <Color>[Color(0xFF15151A), Color(0xFF0E0E11), Color(0xFF08080A)]
        : const <Color>[
            Color(0xFFF9FBFE),
            Color(0xFFEFF2F8),
            Color(0xFFE6EBF4),
          ];
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
          stops: const <double>[0, 0.42, 1],
        ).createShader(rect),
    );
  }

  /// 第二层：顶部光晕。
  ///
  /// 光源在屏幕上方偏外，光从顶上洒下来 —— 这是整套分层（卡片投影朝下）
  /// 唯一自洽的方向。浅色给的 alpha 大得多（0.42 对 0.055），因为白底上
  /// 白光的可加空间本来就小，同样的 5% 在 #EFF2F8 上等于没画。
  void _paintHalo(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    final double alpha = (dark ? 0.055 : 0.42) * intensity;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -1.1),
          radius: 1.05,
          colors: <Color>[
            Colors.white.withValues(alpha: alpha),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(rect),
    );
  }

  /// 第三层：45 度斜细纹。
  ///
  /// 深色用白、浅色用冷灰 —— 深色底上压暗等于没画（已经到底了），
  /// 只能提亮；浅色反过来，提亮会糊成一片白，只能压暗。
  /// [Color] 取 #2B3346 / #1D2534 这类带蓝的深灰，而不是纯灰：纯灰压在
  /// #F5F6FA 上会读出一点脏褐，蓝灰才和整套冷色板同族。
  void _paintHatch(Canvas canvas, Size size) {
    final double alpha = (dark ? 0.030 : 0.026) * intensity;
    final Color ink = dark
        ? Colors.white.withValues(alpha: alpha)
        : const Color(0xFF2B3346).withValues(alpha: alpha);
    final Paint paint = Paint()
      ..color = ink
      ..strokeWidth = 1.1
      ..isAntiAlias = true;
    final double span = size.width + size.height;
    for (double d = -size.height; d < span; d += _hatchStep) {
      canvas.drawLine(
        Offset(d, 0),
        Offset(d + size.height, size.height),
        paint,
      );
    }
  }

  /// 第四层：错位网点。
  ///
  /// 用 drawPoints 一次画完，而不是几千次 drawRect —— 一屏 780x1688 上
  /// 大约 5800 个点，逐个画会让首帧多花几毫秒，合批之后基本无感。
  /// 隔行右移半格（错位排列）是为了避免形成竖向条带：正视网格会读出
  /// 「表格线」，错位之后只读成「颗粒」。
  void _paintGrain(Canvas canvas, Size size) {
    final double alpha = (dark ? 0.044 : 0.034) * intensity;
    final Color ink = dark
        ? Colors.white.withValues(alpha: alpha)
        : const Color(0xFF1D2534).withValues(alpha: alpha);
    final Paint paint = Paint()
      ..color = ink
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    final List<Offset> dots = <Offset>[];
    int row = 0;
    for (double y = _grainStep * 0.5; y < size.height; y += _grainStep) {
      final double shift = row.isEven ? 0 : _grainStep * 0.5;
      for (double x = _grainStep * 0.5 + shift;
          x < size.width;
          x += _grainStep) {
        dots.add(Offset(x, y));
      }
      row += 1;
    }
    if (dots.isEmpty) {
      return;
    }
    canvas.drawPoints(ui.PointMode.points, dots, paint);
  }

  @override
  bool shouldRepaint(_BackdropPainter oldDelegate) =>
      oldDelegate.dark != dark || oldDelegate.intensity != intensity;
}

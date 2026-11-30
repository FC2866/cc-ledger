import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../domain/summary_tone.dart';

/// 情绪档 → 卡面染色用的色相（V22 / L17）。
///
/// 【为什么单独一个文件，而不是写进 domain/summary_tone.dart】
/// 那个文件是判据：给定余额与支出算出档位，它必须能脱离 Flutter 单测。
/// 一旦 import material，测试就得起 widget 环境才跑得动。判据与配色分开，
/// 各测各的。
///
/// 【四档的色相为什么是这四个】
/// - positive 走主题里的收入绿：和「本月收入」「正的结余」同一套色，
///   读者不必重新学一遍颜色的意思。
/// - tight 走琥珀 #E0A33E：它必须和绿、红都分得开，又不能像警告红那样
///   让人以为已经出事。「还撑得住但别再加码」正好是这个色。
/// - negative 走 scheme.error 的色相（不直接用，见下）：它是这个主题里
///   唯一被保证过对比度、且在深浅两套里都被调过的红。
/// - neutral 给一个几乎不着色的白：数据没到时不该表态。深色下是
///   onSurfaceVariant（那一档灰在 #0E0E10 上是「一块没有色相的面」），
///   浅色下必须是纯白 —— 见 neutral 分支的注释。
///
/// 【为什么不直接返回 scheme.error 那个 Color 对象】返回它也能用，但
/// 深色主题的 error 是提亮版（#FF6B6B 一类的亮红），浅色是压暗版；
/// 染色只要色相，太饱和会把整块卡压成警告条。这里统一降一档饱和度用的
/// 是同一个色相的柔和版，深浅各给一个。
Color summaryToneColor(SummaryTone tone, ColorScheme scheme) {
  final bool isDark = scheme.brightness == Brightness.dark;
  switch (tone) {
    case SummaryTone.positive:
      return AppTheme.incomeColor(scheme.brightness);
    case SummaryTone.tight:
      return isDark ? const Color(0xFFE8B25C) : const Color(0xFFB4761A);
    case SummaryTone.negative:
      // 取 error 的色相但压暗一档：整块卡的底不该和「删除」按钮一个亮度。
      return isDark
          ? Color.alphaBlend(scheme.error.withValues(alpha: 0.75), Colors.black)
          : Color.alphaBlend(
              scheme.error.withValues(alpha: 0.85), Colors.black);
    case SummaryTone.neutral:
      // 【V28 / 白天质感】浅色下中性档不染色。
      //
      // 原来两种模式都给 onSurfaceVariant（浅色是 #5A5F6B）。灰压到 10%
      // 再叠 topHighlight 那层白光，得到一层既不是灰也不是白的米粉色脏调：
      // 概览卡是这一屏最重的一块，它先脏了，整页就显旧，读者还会以为
      // 「这块在报警」。浅色下返回纯白 —— 压 10% 白仍是白，卡片就是一张
      // 干净的白卡，高度交给双层投影。情绪色只在真有好坏时才出现。
      return isDark ? scheme.onSurfaceVariant : Colors.white;
  }
}

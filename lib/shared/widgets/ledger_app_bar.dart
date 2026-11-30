import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';
import 'page_header.dart';

/// 二级页的顶栏：34 号大标题 + 13 号副标题，替掉 Material 默认那条 22 号小标题。
///
/// 为什么不是「把 PageHeader 塞进 body」：二级页的 body 多数是 ListView，
/// 把页头当第一项的话，滚动时标题会跟着走掉；而这些页的标题是**导航锚点**
/// （「分类管理」「数据管理」），滚到一半看不见自己在哪一页更糟。
/// 所以这里做成 PreferredSizeWidget 顶栏，位置固定、样式与首页一致。
class LedgerAppBar extends StatelessWidget implements PreferredSizeWidget {
  const LedgerAppBar({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const <Widget>[],
    this.automaticallyImplyLeading = true,
    this.leading,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final bool automaticallyImplyLeading;

  /// 自定义左位（批量态那颗关闭按钮走这里）。给了就不画返回箭头。
  final Widget? leading;

  /// 34 * 1.1 + 4 + 13 * 1.2 + 上 4 + 下 12 ≈ 74。
  static const double _height = 74;

  /// 【为什么这里要自己加状态栏高度】Material 的 AppBar 在 Scaffold 里从
  /// y=0 开始布局，状态栏那块是它自己用 SafeArea 让出来的 —— 也就是说
  /// preferredSize 必须把状态栏算进去，否则真机上标题会被状态栏压掉一截
  /// （测试环境 padding 为 0，这个问题在测试里永远看不见）。
  ///
  /// 取 implicitView 而不是 MediaQuery：preferredSize 是 getter，拿不到
  /// BuildContext。移动端是单窗口，implicitView 就是它；多窗口场景下
  /// 会偏一个状态栏高度，代价可接受。
  @override
  Size get preferredSize {
    final double top =
        WidgetsBinding.instance.platformDispatcher.implicitView?.padding.top ??
            0;
    return Size.fromHeight(_height + top);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool canPop =
        automaticallyImplyLeading && Navigator.of(context).canPop();
    // 【V28】浅色下顶栏压在带纹理的底上：页面基色 #EFF2F8 会让它看起来
    // 像一整块没上色的灰板。改成卡片的纯白，顶栏与内容才读成两层。
    // 深色不动 —— 那里 #0E0E10 与页面同色，无边界的顶栏本来就更干净。
    final bool isDark = theme.brightness == Brightness.dark;
    return Material(
      color: isDark
          ? theme.colorScheme.surface
          : AppTheme.surfaceCard(Brightness.light),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: _height,
          child: PageHeader(
            title: title,
            subtitle: subtitle,
            leading: leading ?? (canPop ? const HeaderBackButton() : null),
            actions: actions,
            padding: EdgeInsets.fromLTRB(
              canPop || leading != null ? 8 : 20,
              4,
              12,
              12,
            ),
          ),
        ),
      ),
    );
  }
}

/// 供 [_height] 之外的页面（需要自己算滚动留白时）引用。
const double kLedgerAppBarHeight = 74;

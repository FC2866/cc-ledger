import 'package:flutter/material.dart';

/// 图标字符串 -> IconData 的预制映射。
///
/// 数据库里 categories.icon / accounts.icon / projects.icon 存的是**稳定字符串键**
/// （'restaurant'、'wechat'），不是码点 —— 换图标库、换主题都不用迁移数据。
///
/// 映射表按用途分组（[groups]），选择器直接照着分组铺格子。
/// 表外一律给 [fallbackIcon] 而不是抛异常：一个分类图标缺失，
/// 不该让记账页白屏。
class LedgerIcons {
  const LedgerIcons._();

  /// 分类、账户、项目的图标表。
  ///
  /// 新增键只往后加，**不要改名**：老账本里存的是字符串，
  /// 改名等于把用户所有老分类的图标一次性清空。
  static const Map<String, IconData> table = <String, IconData>{
    // ---------------------------------------------------------- 日常支出
    'restaurant': Icons.restaurant,
    'coffee': Icons.local_cafe_outlined,
    'commute': Icons.directions_bus,
    'car': Icons.directions_car_outlined,
    'shopping': Icons.shopping_bag_outlined,
    'clothes': Icons.checkroom_outlined,
    'home': Icons.home_outlined,
    'utilities': Icons.bolt_outlined,
    'entertainment': Icons.sports_esports_outlined,
    'movie': Icons.movie_outlined,
    'travel': Icons.flight_takeoff_outlined,
    'medical': Icons.local_hospital_outlined,
    'fitness': Icons.fitness_center_outlined,
    'education': Icons.menu_book_outlined,
    'pet': Icons.pets_outlined,
    'gift': Icons.card_giftcard_outlined,
    'phone': Icons.smartphone,
    'subscription': Icons.autorenew_outlined,
    'more': Icons.more_horiz,
    // ---------------------------------------------------------- 副业经营
    'inventory': Icons.inventory_2_outlined,
    'booth': Icons.storefront_outlined,
    'package': Icons.local_shipping_outlined,
    'material': Icons.category_outlined,
    'rent': Icons.store_mall_directory_outlined,
    'marketing': Icons.campaign_outlined,
    'labor': Icons.handyman_outlined,
    'fuel': Icons.local_gas_station_outlined,
    // -------------------------------------------------------------- 收入
    'salary': Icons.account_balance_wallet_outlined,
    'parttime': Icons.work_outline,
    'sales': Icons.point_of_sale,
    'bonus': Icons.redeem_outlined,
    'refund': Icons.replay_outlined,
    'interest': Icons.savings_outlined,
    'invest': Icons.trending_up_rounded,
    'loan': Icons.request_quote_outlined,
    // -------------------------------------------------------------- 账户
    'wechat': Icons.chat_bubble_outline,
    'alipay': Icons.account_balance_wallet,
    'bank': Icons.account_balance,
    'cash': Icons.payments_outlined,
    'card': Icons.credit_card_outlined,
    'wallet': Icons.wallet_outlined,
    // -------------------------------------------------------------- 项目
    'project': Icons.flag_outlined,
    'transfer': Icons.swap_horiz_rounded,
    'personal': Icons.person_outline,
    'team': Icons.groups_outlined,
    'shop': Icons.storefront,
    'target': Icons.track_changes_outlined,
    'chart': Icons.bar_chart_rounded,
    // -------------------------------------------------------------- 通用
    'tag': Icons.sell_outlined,
    'star': Icons.star_outline_rounded,
    'heart': Icons.favorite_outline_rounded,
    'book': Icons.book_outlined,
    'camera': Icons.photo_camera_outlined,
    'music': Icons.music_note_outlined,
    'game': Icons.videogame_asset_outlined,
    'cloud': Icons.cloud_outlined,
    'shield': Icons.shield_outlined,
    'spark': Icons.auto_awesome_outlined,
  };

  /// 选择器里的分组顺序。分组只影响展示，不影响存取。
  static const List<LedgerIconGroup> groups = <LedgerIconGroup>[
    LedgerIconGroup('日常支出', <String>[
      'restaurant',
      'coffee',
      'commute',
      'car',
      'shopping',
      'clothes',
      'home',
      'utilities',
      'entertainment',
      'movie',
      'travel',
      'medical',
      'fitness',
      'education',
      'pet',
      'gift',
      'phone',
      'subscription',
      'more',
    ]),
    LedgerIconGroup('副业经营', <String>[
      'inventory',
      'booth',
      'package',
      'material',
      'rent',
      'marketing',
      'labor',
      'fuel',
    ]),
    LedgerIconGroup('收入', <String>[
      'salary',
      'parttime',
      'sales',
      'bonus',
      'refund',
      'interest',
      'invest',
      'loan',
    ]),
    LedgerIconGroup('账户', <String>[
      'wechat',
      'alipay',
      'bank',
      'cash',
      'card',
      'wallet',
    ]),
    LedgerIconGroup('项目', <String>[
      'project',
      'transfer',
      'personal',
      'team',
      'shop',
      'target',
      'chart',
    ]),
    LedgerIconGroup('通用', <String>[
      'tag',
      'star',
      'heart',
      'book',
      'camera',
      'music',
      'game',
      'cloud',
      'shield',
      'spark',
    ]),
  ];

  /// 未知键的兜底图标。
  static const IconData fallbackIcon = Icons.label_outline;

  /// 该键是否在映射表里（emoji 不算）。
  static bool isKnown(String? icon) => icon != null && table.containsKey(icon);

  /// 是否该按 emoji 文本渲染：1-2 个非 ASCII 字符。
  static bool isEmoji(String? icon) {
    if (icon == null || icon.isEmpty || icon.length > 2) return false;
    return icon.codeUnitAt(0) > 0x7F;
  }

  /// 取图标，未知键返回 [fallbackIcon]。
  static IconData resolve(String? icon) => table[icon] ?? fallbackIcon;

  /// 图标的中文名，给选择器的无障碍朗读用。
  static String labelOf(String key) {
    for (final LedgerIconGroup group in groups) {
      if (group.keys.contains(key)) return group.label;
    }
    return '图标';
  }
}

/// 一组同用途的图标键。
class LedgerIconGroup {
  const LedgerIconGroup(this.label, this.keys);

  final String label;
  final List<String> keys;
}

/// 统一渲染一个分类/账户图标：Material 图标或 emoji 文本。
///
/// 尺寸锁死成正方形，保证网格里所有格子等高 —— 混排 emoji 与 Icon 时
/// 不锁尺寸会出现「带 emoji 的那一格矮 2px」的参差。
class LedgerIcon extends StatelessWidget {
  const LedgerIcon(
    this.icon, {
    super.key,
    this.size = 20,
    this.color,
    this.emojiScale = 1.0,
    this.fallback,
  });

  /// 数据库里的图标键。
  final String? icon;
  final double size;
  final Color? color;

  /// 表外键的兜底图标。为 null 时用 [LedgerIcons.fallbackIcon]。
  ///
  /// 存在的理由：「账户 ▾」这种语义明确的胶囊，图标键为空时应该显示
  /// 一个钱包而不是一个标签；兜底跟着用途走，不该是全局唯一那一个。
  final IconData? fallback;

  /// emoji 字号相对 [size] 的比例（emoji 字形本身偏小，需要时略放大）。
  final double emojiScale;

  @override
  Widget build(BuildContext context) {
    if (LedgerIcons.isEmoji(icon)) {
      return SizedBox(
        width: size,
        height: size,
        child: Center(
          child: Text(
            icon!,
            style: TextStyle(fontSize: size * emojiScale, height: 1),
          ),
        ),
      );
    }
    final IconData data = LedgerIcons.isKnown(icon)
        ? LedgerIcons.resolve(icon)
        : (fallback ?? LedgerIcons.fallbackIcon);
    return Icon(data, size: size, color: color);
  }
}

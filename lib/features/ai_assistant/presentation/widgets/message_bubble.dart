/// 对话里的一颗气泡。
///
/// 【为什么不用聊天软件那套配色】右绿左白会把「我说的话」读成消息记录，
/// 而这一页每句话最后都要落到账上。所以用户侧只用一层极淡的主色底，AI 侧用
/// 和卡片同族的 panel 面 —— 两边都是「纸」，只是朝向不同，卡片贴上去才不突兀。
library;

import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.text,
    required this.isUser,
    this.trailing,
  });

  final String text;
  final bool isUser;

  /// 气泡下方的可选小挂件（时间、来源标记）。
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final double maxWidth = MediaQuery.sizeOf(context).width * 0.78;

    // 气泡的两个下角收窄一档：一排放两三条时，谁是最后一条一眼能看出来，
    // 不必再画一条分隔线。
    final BoxDecoration decoration = isUser
        ? BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.14),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(AppTheme.radiusCard),
              topRight: Radius.circular(AppTheme.radiusCard),
              bottomLeft: Radius.circular(AppTheme.radiusCard),
              bottomRight: Radius.circular(AppTheme.radiusSmall),
            ),
          )
        : AppTheme.panelDecoration(scheme, radius: AppTheme.radiusCard);

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment:
            isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Container(
              key: ValueKey<String>(
                isUser ? 'assistant-bubble-user' : 'assistant-bubble-ai',
              ),
              padding: const EdgeInsets.fromLTRB(13, 9, 13, 10),
              decoration: decoration,
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.35,
                  color: scheme.onSurface,
                ),
              ),
            ),
          ),
          if (trailing != null) ...<Widget>[
            const SizedBox(height: 4),
            trailing!,
          ],
        ],
      ),
    );
  }
}

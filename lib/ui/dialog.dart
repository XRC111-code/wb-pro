import 'package:flutter/material.dart';

import 'theme.dart';

/// 白板自己的对话框。
///
/// 不用 Material 的 `AlertDialog`：它是「浅色圆角卡片 + 标题栏 + 分割线」
/// 那一套，和这里的无框深绿浮层放在一起，像从另一个应用里弹出来的。这个
/// 版本只有一块深绿面板、一行标题、若干动作，和底栏、菜单共享同一套颜色。
class WbDialog extends StatelessWidget {
  const WbDialog({
    super.key,
    required this.title,
    required this.child,
    this.actions = const <Widget>[],
    this.width = 420,
  });

  final String title;
  final Widget child;
  final List<Widget> actions;
  final double width;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final maxWidth = media.width - 32;
    // 高度也要封顶：`showDialog` 的 route 在某些窗口尺寸下给的是无界约束，
    // 只限宽不限高时，一份长长的快捷键表会从屏幕顶上溢出去。
    final maxHeight = media.height - 80;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: width.clamp(240, maxWidth),
        maxHeight: maxHeight,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: WbTheme.shellRaised,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.45),
              blurRadius: 40,
              offset: const Offset(0, 16),
            ),
          ],
        ),
        child: Material(
          // 没有 Material 祖先时，Text 会退化成 Flutter 的「红字 + 下划线」
          // 警示样式 —— 自己写的对话框必须自己铺这一层。
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: DefaultTextStyle(
              style: const TextStyle(
                fontFamily: WbTheme.fontFamily,
                fontSize: 13,
                color: WbTheme.shellInk,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    title,
                    style: const TextStyle(
                      fontFamily: WbTheme.fontFamily,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: WbTheme.shellInk,
                    ),
                  ),
                  const SizedBox(height: 14),
                  // 内容超高时只滚内容，标题和按钮钉住。
                  Flexible(child: SingleChildScrollView(child: child)),
                  if (actions.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        for (var i = 0; i < actions.length; i++) ...<Widget>[
                          if (i > 0) const SizedBox(width: 8),
                          actions[i],
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 对话框里的按钮。深绿底上两种层级：主操作是实心绿，其余是浅色文字。
class WbDialogAction extends StatefulWidget {
  const WbDialogAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.danger = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool primary;

  /// 破坏性操作（清空、放弃修改）：主按钮换成红色，不用品牌绿。
  final bool danger;

  @override
  State<WbDialogAction> createState() => _WbDialogActionState();
}

class _WbDialogActionState extends State<WbDialogAction> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final Color background;
    final Color foreground;
    final Color border;
    if (widget.primary) {
      final base = widget.danger ? const Color(0xFFE94634) : WbTheme.accent;
      background = enabled ? base : base.withValues(alpha: 0.35);
      foreground = Colors.white;
      border = Colors.transparent;
    } else {
      background = enabled && _hover
          ? Colors.white.withValues(alpha: 0.10)
          : Colors.transparent;
      foreground = WbTheme.shellInk.withValues(alpha: enabled ? 0.9 : 0.35);
      border = Colors.white.withValues(alpha: enabled ? 0.16 : 0.06);
    }

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: border),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              fontFamily: WbTheme.fontFamily,
              fontSize: 13,
              fontWeight: widget.primary ? FontWeight.w600 : FontWeight.w400,
              color: foreground,
            ),
          ),
        ),
      ),
    );
  }
}

/// 打开一个 [WbDialog]，返回它的 `pop` 值。
Future<T?> showWbDialog<T>({
  required BuildContext context,
  required String title,
  required Widget child,
  List<Widget> actions = const <Widget>[],
  double width = 420,
  bool barrierDismissible = true,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    builder: (dialogContext) => Center(
      child: WbDialog(
        title: title,
        width: width,
        actions: actions,
        child: child,
      ),
    ),
  );
}

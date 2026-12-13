import 'package:flutter/material.dart';

import 'theme.dart';

/// 深绿外壳上的浮层菜单。
///
/// 桌面端不用 `showModalBottomSheet`：那是手机的手势语言 —— 从屏幕底下
/// 顶起一整块、带拖拽条、还要把背后的画布压暗。鼠标用户点左下角一个
/// 「菜单」，期待的是按钮旁边弹出一小块，点别处就收起来，画布始终看得见。
///
/// 所以这里有两条路径：
/// - 桌面：[WbMenuPanel] 是一块贴在底栏上方的深绿浮层，无遮罩；
/// - 窄屏：同一份 [WbMenuContent] 塞进 bottom sheet，手势习惯不变。
class WbMenuPanel extends StatelessWidget {
  const WbMenuPanel({
    super.key,
    required this.child,
    this.width = 320,
    this.maxHeight = 560,
  });

  final Widget child;
  final double width;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width, maxHeight: maxHeight),
      child: DecoratedBox(
        // 和底栏同一块深绿：菜单看起来是从工具条里长出来的，而不是另一套
        // 主题里弹出来的一个 Material 面板。
        decoration: BoxDecoration(
          color: WbTheme.shell,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.38),
              blurRadius: 26,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Material(
            type: MaterialType.transparency,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 菜单内容：顶部文档名 + 若干分组。
///
/// 桌面浮层和窄屏 bottom sheet 共用这一份，两边的信息架构不会漂移。
class WbMenuContent extends StatelessWidget {
  const WbMenuContent({
    super.key,
    required this.title,
    required this.children,
    this.dirty = false,
    this.onTitleTap,
    this.footer,
  });

  final String title;
  final bool dirty;
  final VoidCallback? onTitleTap;
  final List<Widget> children;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _Header(title: title, dirty: dirty, onTap: onTitleTap),
          for (final child in children) child,
          if (footer != null) ...<Widget>[
            const SizedBox(height: 6),
            Divider(height: 1, color: Colors.white.withValues(alpha: 0.07)),
            footer!,
          ],
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.title, required this.dirty, this.onTap});

  final String title;
  final bool dirty;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      hoverColor: WbTheme.shellHover,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 12, 8),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: WbTheme.fontFamily,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: WbTheme.shellInk,
                ),
              ),
            ),
            if (dirty)
              Container(
                width: 6,
                height: 6,
                decoration: const BoxDecoration(
                  color: WbTheme.accentDark,
                  shape: BoxShape.circle,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class WbMenuGroup extends StatelessWidget {
  const WbMenuGroup({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 3),
          child: Text(
            title,
            style: const TextStyle(
              fontFamily: WbTheme.fontFamily,
              fontSize: 11,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.4,
              color: WbTheme.shellMuted,
            ),
          ),
        ),
        ...children,
      ],
    );
  }
}

/// 一行菜单项。高度 32：桌面鼠标点得准，也足够密 —— 一个菜单能看到
/// 十二三项，而不是像手机列表那样滑三次。
class WbMenuItem extends StatefulWidget {
  const WbMenuItem({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.shortcut,
    this.danger = false,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final String? shortcut;
  final VoidCallback? onTap;
  final bool danger;
  final bool selected;

  @override
  State<WbMenuItem> createState() => _WbMenuItemState();
}

class _WbMenuItemState extends State<WbMenuItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final Color color;
    if (!enabled) {
      color = WbTheme.shellMuted.withValues(alpha: 0.38);
    } else if (widget.danger) {
      color = const Color(0xFFFF7A7A);
    } else if (widget.selected) {
      color = WbTheme.accentDark;
    } else {
      color = WbTheme.shellInk;
    }

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 32,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: enabled && _hover ? WbTheme.shellHover : null,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            children: <Widget>[
              Icon(widget.icon,
                  size: 16,
                  color: color.withValues(alpha: enabled ? 0.82 : 0.38)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: WbTheme.fontFamily,
                    fontSize: 13,
                    color: color,
                  ),
                ),
              ),
              if (widget.shortcut != null) ...<Widget>[
                const SizedBox(width: 18),
                Text(
                  widget.shortcut!,
                  style: TextStyle(
                    fontFamily: WbTheme.fontFamily,
                    fontSize: 10.5,
                    color: WbTheme.shellMuted
                        .withValues(alpha: enabled ? 0.75 : 0.35),
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures()
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

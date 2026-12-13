import 'package:flutter/material.dart';

import 'dialog.dart';
import 'theme.dart';

class _Shortcut {
  const _Shortcut(this.keys, this.description);

  final String keys;
  final String description;
}

class _Group {
  const _Group(this.title, this.items);

  final String title;
  final List<_Shortcut> items;
}

const List<_Group> _shortcuts = <_Group>[
  _Group('工具', <_Shortcut>[
    _Shortcut('V', '选择'),
    _Shortcut('H', '抓手（也可按住空格）'),
    _Shortcut('P', '画笔'),
    _Shortcut('M', '荧光笔'),
    _Shortcut('E', '橡皮（擦笔迹时只断开被擦的那一段）'),
    _Shortcut('K', '激光笔'),
    _Shortcut('R / O / D', '矩形 / 椭圆 / 菱形'),
    _Shortcut('A / L', '箭头 / 直线'),
    _Shortcut('T / N', '文本 / 便签'),
    _Shortcut('选中笔迹', '属性面板里有「笔迹整理」，可转成直线/箭头/矩形/椭圆'),
  ]),
  _Group('编辑', <_Shortcut>[
    _Shortcut('Ctrl+Z', '撤销'),
    _Shortcut('Ctrl+Shift+Z / Ctrl+Y', '重做'),
    _Shortcut('Ctrl+C / X / V', '复制 / 剪切 / 粘贴'),
    _Shortcut('Ctrl+D', '创建副本'),
    _Shortcut('Ctrl+A', '全选'),
    _Shortcut('Delete', '删除选中'),
    _Shortcut('方向键', '微移 1px（Shift 为 10px）'),
    _Shortcut('Ctrl+] / [', '上移 / 下移一层'),
    _Shortcut('Ctrl+Shift+] / [', '置顶 / 置底'),
  ]),
  _Group('文件', <_Shortcut>[
    _Shortcut('Ctrl+N', '新建'),
    _Shortcut('Ctrl+O', '打开'),
    _Shortcut('Ctrl+S', '保存'),
    _Shortcut('Ctrl+Shift+S', '另存为'),
    _Shortcut('Ctrl+E', '导出 PNG'),
  ]),
  _Group('视图', <_Shortcut>[
    _Shortcut('滚轮 / 双指', '平移'),
    _Shortcut('Ctrl+滚轮', '以光标为中心缩放'),
    _Shortcut('Ctrl+= / Ctrl+-', '放大 / 缩小'),
    _Shortcut('Ctrl+0', '实际大小（100%）'),
    _Shortcut('Shift+1', '适应内容'),
    _Shortcut('Ctrl+G', '显示/隐藏网格'),
    _Shortcut('Ctrl+Shift+G', '吸附到网格'),
    _Shortcut('Ctrl+Shift+V', '视频展台'),
    _Shortcut('Ctrl+Shift+L', '图层面板'),
    _Shortcut('Ctrl+Alt+P', '属性面板'),
    _Shortcut('空格拖动 / 中键拖动', '平移画布'),
    _Shortcut('Shift 拖拽', '绘制正方形 / 等比箭头'),
    _Shortcut('Shift 旋转', '按 15° 步进'),
  ]),
];

Future<void> showShortcutsDialog(BuildContext context) {
  return showWbDialog<void>(
    context: context,
    title: '快捷键',
    width: 560,
    child: SizedBox(
      width: 520,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (final group in _shortcuts) ...<Widget>[
            Text(
              group.title,
              style: const TextStyle(
                fontFamily: WbTheme.fontFamily,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
                color: WbTheme.accentDark,
              ),
            ),
            const SizedBox(height: 5),
            for (final item in group.items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2.5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SizedBox(
                      width: 156,
                      child: Text(
                        item.keys,
                        style: const TextStyle(
                          fontFamily: WbTheme.fontFamily,
                          fontSize: 12,
                          color: WbTheme.shellInk,
                          fontFeatures: <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        item.description,
                        style: const TextStyle(
                          fontFamily: WbTheme.fontFamily,
                          fontSize: 12,
                          height: 1.45,
                          color: WbTheme.shellMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
          ],
        ],
      ),
    ),
    actions: <Widget>[
      WbDialogAction(
        label: '知道了',
        primary: true,
        onPressed: () => Navigator.of(context).pop(),
      ),
    ],
  );
}

Future<void> showAboutWbPro(BuildContext context) {
  return showWbDialog<void>(
    context: context,
    title: '关于 wb-pro',
    width: 420,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: <Color>[Color(0xFF4C8DFF), Color(0xFF2F5BFF)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.gesture, size: 18, color: Colors.white),
            ),
            const SizedBox(width: 10),
            const Text(
              '1.6.0',
              style: TextStyle(
                fontFamily: WbTheme.fontFamily,
                fontSize: 13,
                color: WbTheme.shellMuted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const Text(
          '手绘、荧光笔、形状、箭头、文本、便签与图片，全部落在同一块无限画布上。'
          '文档保存为自包含的 .wbpro（图片内嵌），也可以导出 PNG 与可编辑的 SVG。',
          style: TextStyle(
            fontFamily: WbTheme.fontFamily,
            fontSize: 13,
            height: 1.6,
            color: WbTheme.shellInk,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Flutter 构建，同一套代码运行在 Windows、macOS、Linux 与 Android 上。',
          style: TextStyle(
            fontFamily: WbTheme.fontFamily,
            fontSize: 13,
            height: 1.6,
            color: WbTheme.shellInk,
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'github.com/XRC111-code/wb-pro',
          style: TextStyle(
            fontFamily: WbTheme.fontFamily,
            fontSize: 12,
            color: WbTheme.accentDark,
          ),
        ),
        const SizedBox(height: 16),
        Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
        const SizedBox(height: 12),
        // HarmonyOS Sans 的许可要求在使用它的软件里给出显著署名。
        const Text(
          '界面字体 HarmonyOS Sans SC © 2021 华为终端有限公司，依据 HarmonyOS Sans 字体许可协议使用。'
          '界面组件基于 miuix Flutter 移植版（Apache-2.0）。',
          style: TextStyle(
            fontFamily: WbTheme.fontFamily,
            fontSize: 11,
            height: 1.6,
            color: WbTheme.shellMuted,
          ),
        ),
      ],
    ),
    actions: <Widget>[
      WbDialogAction(
        label: '关闭',
        primary: true,
        onPressed: () => Navigator.of(context).pop(),
      ),
    ],
  );
}

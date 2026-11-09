import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'model/canvas_style.dart';
import 'state/stage_controller.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

class WbApp extends StatefulWidget {
  const WbApp({super.key, this.stageController});

  /// 测试用：注入一个带假摄像头的展台控制器。正常运行时为 null，
  /// 由 [HomePage] 自己创建真摄像头。
  final StageController? stageController;

  @override
  State<WbApp> createState() => _WbAppState();
}

class _WbAppState extends State<WbApp> {
  ThemeMode _mode = ThemeMode.dark;

  void _toggleTheme() {
    setState(() {
      _mode = _mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'wb-pro',
      debugShowCheckedModeBanner: false,
      theme: WbTheme.light(),
      darkTheme: WbTheme.dark(),
      themeMode: _mode,
      // 放在 builder 里而不是包在 MaterialApp 外面：themeMode 解析成实际
      // 亮度这一步发生在 MaterialApp 内部，外面拿不到当前是深色还是浅色。
      builder: (context, child) {
        final brightness = Theme.of(context).brightness;
        return MiuixTheme(
          data: WbTheme.miuixThemeData(brightness),
          child: DefaultTextStyle.merge(
            style: const TextStyle(fontFamily: WbTheme.fontFamily),
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
      home: HomePage(
        onToggleTheme: _toggleTheme,
        stageController: widget.stageController,
        // 首启的空白文档用和界面一致的底色。深色界面配一张白纸，一打开就
        // 像没加载完；之后这块底色归文档所有，切主题不再跟着变。
        // 深色用 kCanvasGreen：与底栏外壳同一个绿，整窗连成一整片。
        initialCanvasColor:
            _mode == ThemeMode.dark ? kCanvasGreen : kCanvasPaper,
      ),
    );
  }
}

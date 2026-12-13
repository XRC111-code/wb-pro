import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:wb_pro/model/element.dart';
import 'package:wb_pro/model/ink.dart';
import 'package:wb_pro/render/painting.dart';
import 'package:wb_pro/state/editor_controller.dart';

List<ui.Offset> _line(double length, {double step = 1}) => <ui.Offset>[
      for (var x = 0.0; x <= length; x += step) ui.Offset(x, 0),
    ];

/// 一条水平笔迹在每种 x 上的「厚度」（不透明像素数）。
Future<List<int>> _thicknessProfile(ui.Image image, int height) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final width = image.width;
  final profile = List<int>.filled(width, 0);
  for (var x = 0; x < width; x++) {
    var count = 0;
    for (var y = 0; y < height; y++) {
      final i = (y * width + x) * 4;
      if (data!.getUint8(i + 3) > 0) count++;
    }
    profile[x] = count;
  }
  return profile;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('墨迹几何', () {
    test('起笔和收笔都比中段细（收锋生效）', () {
      final g = computeTaperedInk(_line(100), const <double>[], 10);
      final mid = g.halfWidths[g.length ~/ 2];
      expect(g.halfWidths.first, lessThan(mid));
      expect(g.halfWidths.last, lessThan(mid));
      // 起笔 62%、收笔 58%（ParkerEasiNote 的系数），不是收成 0。
      expect(g.halfWidths.first, closeTo(mid * 0.62, 0.05));
      expect(g.halfWidths.last, closeTo(mid * 0.58, 0.05));
    });

    test('没有压感数据时也按 0.5 出笔锋，而不是等宽', () {
      final g = computeTaperedInk(_line(100), const <double>[], 8);
      final widths = g.halfWidths.toSet();
      expect(widths.length, greaterThan(3));
    });

    test('密集采样被抽稀到约 0.4 的间距', () {
      final points = _line(100, step: 0.2);
      final g = computeTaperedInk(points, const <double>[], 10);
      expect(g.length, lessThan(points.length));
      expect(g.length, greaterThan(40));
    });

    test('压力大的一段更粗', () {
      final points = _line(100);
      final pressures = <double>[
        for (var i = 0; i < points.length; i++) i < 50 ? 0.2 : 0.9,
      ];
      final g = computeTaperedInk(points, pressures, 10);
      // 取中段避开收锋区。
      expect(g.halfWidths[25], lessThan(g.halfWidths[75]));
    });

    test('单点生成一个圆而不是空路径', () {
      final path = taperedInkPath(const <ui.Offset>[ui.Offset(5, 5)], const <double>[], 10);
      expect(path.getBounds().width, greaterThan(5));
    });

    test('轮廓折线覆盖整条笔迹，且点数足够密', () {
      final g = computeTaperedInk(_line(100), const <double>[], 10);
      final outline = taperedInkOutlinePoints(g);
      expect(outline.length, greaterThan(100));
      final xs = outline.map((p) => p.dx);
      expect(xs.reduce((a, b) => a < b ? a : b), closeTo(0, 0.6));
      expect(xs.reduce((a, b) => a > b ? a : b), closeTo(100, 0.6));
    });
  });

  group('墨迹渲染', () {
    testWidgets('导出到画布时两端确实比中间细', (tester) async {
      await tester.runAsync(() async {
        final stroke = StrokeElement(
          id: 's1',
          frame: const ui.Rect.fromLTWH(10, 10, 200, 20),
          points: <ui.Offset>[
            for (var x = 0.0; x <= 200; x += 2) ui.Offset(x, 10),
          ],
          color: const ui.Color(0xFF000000),
          strokeWidth: 16,
          inkStyle: InkStyle.taper,
        );

        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder, const ui.Rect.fromLTWH(0, 0, 220, 40));
        paintElement(canvas, stroke);
        final image = await recorder.endRecording().toImage(220, 40);
        final profile = await _thicknessProfile(image, 40);
        image.dispose();

        final mid = profile[120];
        expect(mid, greaterThan(10));
        expect(profile[12], lessThan(mid), reason: '起笔应该更细');
        expect(profile[208], lessThan(mid), reason: '收笔应该更细');
      });
    });
  });

  group('笔迹风格接入', () {
    test('新建笔迹使用当前默认风格', () {
      final controller = EditorController();
      controller.applyStyle(inkStyle: InkStyle.taper);
      final stroke = controller.createStroke(const <ui.Offset>[
        ui.Offset(0, 0),
        ui.Offset(10, 0),
        ui.Offset(20, 0),
      ]);
      expect(stroke.inkStyle, InkStyle.taper);
    });

    test('改选中笔迹的风格不影响其他笔迹', () {
      final controller = EditorController();
      final a = controller.createStroke(const <ui.Offset>[
        ui.Offset(0, 0),
        ui.Offset(20, 0),
      ]);
      controller.addElement(a);
      final b = controller.createStroke(const <ui.Offset>[
        ui.Offset(0, 50),
        ui.Offset(20, 50),
      ]);
      controller.addElement(b);

      controller.selectOnly(a.id);
      controller.applyStyle(inkStyle: InkStyle.taper);

      final updated = controller.elements
          .whereType<StrokeElement>()
          .toList(growable: false);
      expect(updated[0].inkStyle, InkStyle.taper);
      expect(updated[1].inkStyle, InkStyle.smooth);
    });

    test('风格存进文档，旧文档缺字段时按平滑读', () {
      final stroke = StrokeElement(
        id: 'el-1',
        frame: const ui.Rect.fromLTWH(0, 0, 40, 10),
        points: const <ui.Offset>[ui.Offset(0, 5), ui.Offset(40, 5)],
        color: const ui.Color(0xFF000000),
        strokeWidth: 3,
        inkStyle: InkStyle.taper,
      );
      final back = WbElement.fromJson(stroke.toJson()) as StrokeElement;
      expect(back.inkStyle, InkStyle.taper);

      final legacy = <String, Object?>{
        'type': 'stroke',
        'id': 'el-2',
        'x': 0,
        'y': 0,
        'w': 10,
        'h': 4,
        'points': <double>[0, 2, 10, 2],
        'color': 0xFF112233,
        'width': 2,
      };
      expect((WbElement.fromJson(legacy) as StrokeElement).inkStyle, InkStyle.smooth);
    });
  });
}

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wb_pro/io/export_png.dart';
import 'package:wb_pro/model/element.dart';

class _Pixels {
  _Pixels(this.width, this.height, this.data);

  final int width;
  final int height;
  final ByteData data;

  ({int r, int g, int b}) at(int x, int y) {
    final i = (y * width + x) * 4;
    return (
      r: data.getUint8(i),
      g: data.getUint8(i + 1),
      b: data.getUint8(i + 2),
    );
  }
}

Future<_Pixels> _decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final result = _Pixels(image.width, image.height, data!);
  image.dispose();
  codec.dispose();
  return result;
}

double _luminance(({int r, int g, int b}) p) =>
    (0.2126 * p.r + 0.7152 * p.g + 0.0722 * p.b) / 255;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('白底上荧光笔可见，且不会盖死下面的深色', (tester) async {
    await tester.runAsync(() async {
      // 一条黑色粗线（模拟被划重点的字），荧光笔横穿它。
      final elements = <WbElement>[
        ArrowElement(
          id: 'ink',
          frame: const Rect.fromLTWH(10, 20, 180, 6),
          start: const Offset(0, 3),
          end: const Offset(180, 3),
          stroke: const Color(0xFF000000),
          strokeWidth: 6,
          endHead: false,
        ),
        StrokeElement(
          id: 'hl',
          frame: const Rect.fromLTWH(0, 12, 200, 24),
          points: const <Offset>[
            Offset(4, 12),
            Offset(100, 12),
            Offset(196, 12),
          ],
          color: const Color(0xFFFFE066),
          strokeWidth: 20,
          highlighter: true,
        ),
      ];

      final bytes = await exportPng(
        elements,
        options: const PngExportOptions(
          pixelRatio: 1,
          padding: 4,
          background: Color(0xFFFFFFFF),
        ),
      );
      final pixels = await _decode(bytes);

      var dark = 0;
      var yellow = 0;
      for (var y = 0; y < pixels.height; y++) {
        for (var x = 0; x < pixels.width; x++) {
          final p = pixels.at(x, y);
          if (_luminance(p) < 0.35) dark++;
          // 42% 透明度压在白底上：黄 (255,224,102) 会变成 (255,242,191) 左右。
          // 判定写成「亮、偏黄、明显不是纯白」比写死阈值稳。
          if (p.r > 240 && p.g > 225 && p.g - p.b > 20 && p.b < 240) yellow++;
        }
      }

      // 荧光带铺满了，但底下的黑线仍然透出深色像素 —— 正片叠底的核心承诺。
      expect(yellow, greaterThan(300), reason: '荧光带没有画出来');
      expect(dark, greaterThan(100), reason: '荧光笔把下面的深色线条盖死了');
    });
  });

  testWidgets('深色画布上荧光笔换成滤色，仍然看得见', (tester) async {
    await tester.runAsync(() async {
      final elements = <WbElement>[
        StrokeElement(
          id: 'hl',
          frame: const Rect.fromLTWH(0, 0, 200, 24),
          points: const <Offset>[
            Offset(4, 12),
            Offset(100, 12),
            Offset(196, 12),
          ],
          color: const Color(0xFFFFE066),
          strokeWidth: 20,
          highlighter: true,
        ),
      ];

      final bytes = await exportPng(
        elements,
        options: const PngExportOptions(
          pixelRatio: 1,
          padding: 4,
          background: Color(0xFF0F261E),
        ),
      );
      final pixels = await _decode(bytes);

      var bright = 0;
      for (var y = 0; y < pixels.height; y++) {
        for (var x = 0; x < pixels.width; x++) {
          if (_luminance(pixels.at(x, y)) > 0.35) bright++;
        }
      }
      // 正片叠底在深底上会把黄色压成黑绿；滤色之后是一条亮带。
      expect(bright, greaterThan(300));
    });
  });
}

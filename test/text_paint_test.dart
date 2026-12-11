import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wb_pro/render/paint_cache.dart';

/// 数一数画面里有多少个不透明像素。
Future<int> _inkPixels(TextPainter painter) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 300, 80));
  painter.paint(canvas, Offset.zero);
  final picture = recorder.endRecording();
  final image = await picture.toImage(300, 80);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  picture.dispose();
  image.dispose();
  if (data == null) return 0;
  var count = 0;
  for (var i = 3; i < data.lengthInBytes; i += 4) {
    if (data.getUint8(i) > 0) count++;
  }
  return count;
}

void main() {
  testWidgets('缓存的 TextPainter 连续两帧都画得出字', (tester) async {
    const style = TextStyle(fontSize: 40, color: Color(0xFF000000));
    await tester.runAsync(() async {
      final first = TextPaintCache.painter(text: 'ABC', style: style, maxWidth: 300);
      final firstPixels = await _inkPixels(first);

      final second = TextPaintCache.painter(text: 'ABC', style: style, maxWidth: 300);
      final secondPixels = await _inkPixels(second);

      expect(identical(first, second), isTrue);
      expect(firstPixels, greaterThan(100));
      expect(secondPixels, firstPixels);
    });
  });
}

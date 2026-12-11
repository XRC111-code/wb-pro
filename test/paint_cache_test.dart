import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wb_pro/model/element.dart';
import 'package:wb_pro/render/paint_cache.dart';

StrokeElement _stroke({double shift = 0}) => StrokeElement(
      id: 'el-$shift',
      frame: Rect.fromLTWH(shift, 0, 100, 20),
      points: <Offset>[
        for (var x = 0; x <= 100; x += 5) Offset(x.toDouble(), 10),
      ],
      color: const Color(0xFF000000),
      strokeWidth: 2,
    );

void main() {
  setUp(() {
    StrokePathCache.clear();
    TextPaintCache.clear();
  });

  test('同一元素重复取路径复用同一个 Path 对象', () {
    final stroke = _stroke();
    final first = StrokePathCache.strokePath(stroke);
    final second = StrokePathCache.strokePath(stroke);
    expect(identical(first, second), isTrue);
  });

  test('点列变了缓存自动失效', () {
    final stroke = _stroke();
    final first = StrokePathCache.strokePath(stroke);
    final moved = stroke.copyWith(
      points: <Offset>[
        for (final p in stroke.points) p + const Offset(0, 1),
      ],
    );
    final second = StrokePathCache.strokePath(moved);
    expect(identical(first, second), isFalse);
  });

  test('两个不同元素哪怕几何一样也各自有 key', () {
    final a = _stroke();
    final b = _stroke(shift: 30);
    // shift 只影响 frame，points 是不同列表实例。
    expect(identical(StrokePathCache.strokePath(a), StrokePathCache.strokePath(b)),
        isFalse);
  });

  test('文本排版按内容 + 样式 + 宽度复用', () {
    const style = TextStyle(fontSize: 20);
    final a = TextPaintCache.painter(text: '课堂笔记', style: style, maxWidth: 300);
    final b = TextPaintCache.painter(text: '课堂笔记', style: style, maxWidth: 300);
    expect(identical(a, b), isTrue);

    final wider = TextPaintCache.painter(text: '课堂笔记', style: style, maxWidth: 400);
    expect(identical(a, wider), isFalse);

    final other = TextPaintCache.painter(text: '课堂笔记2', style: style, maxWidth: 300);
    expect(identical(a, other), isFalse);
  });
}

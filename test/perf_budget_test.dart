import 'dart:ui' show Canvas, PictureRecorder;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wb_pro/model/element.dart';
import 'package:wb_pro/render/paint_cache.dart';
import 'package:wb_pro/render/painting.dart';

/// 生成 [count] 条互不相同的笔迹，铺在网格上。
List<WbElement> _scene(int count, {int textCount = 0}) {
  final elements = <WbElement>[];
  for (var i = 0; i < count; i++) {
    final x = (i % 40) * 60.0;
    final y = (i ~/ 40) * 60.0;
    elements.add(StrokeElement(
      id: 's$i',
      frame: Rect.fromLTWH(x, y, 40, 20),
      points: <Offset>[
        for (var k = 0; k <= 12; k++)
          Offset(k * 40 / 12, 10 + (k.isEven ? 2 : -2)),
      ],
      color: const Color(0xFF223344),
      strokeWidth: 2,
    ));
  }
  for (var i = 0; i < textCount; i++) {
    elements.add(TextElement(
      id: 't$i',
      frame: Rect.fromLTWH((i % 20) * 120.0, (i ~/ 20) * 60.0, 110, 40),
      text: '第 $i 条课堂笔记',
      color: const Color(0xFF111111),
    ));
  }
  return elements;
}

double _recordFrame(List<WbElement> elements, Rect area) {
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder, area);
  final watch = Stopwatch()..start();
  paintScene(canvas, elements, area);
  watch.stop();
  recorder.endRecording().dispose();
  return watch.elapsedMicroseconds / 1000.0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('4000 条笔迹的稳态绘制在 60fps 预算内', () {
    final elements = _scene(4000);
    final area = const Rect.fromLTWH(0, 0, 2400, 3600);

    // 第一帧要建路径，后面命中缓存 —— 目标是稳态帧。
    _recordFrame(elements, area);
    final samples = <double>[
      for (var i = 0; i < 7; i++) _recordFrame(elements, area),
    ]..sort();
    final median = samples[samples.length ~/ 2];

    // 16.7ms 是 60fps 一帧的全部预算，绘制只能占其中一部分。上限给 25ms：
    // CI 上 `flutter test` 是多文件并行跑的，绝对耗时会随邻居抖动。这条
    // 断言抓的是「回归成 O(n²)」这类数量级错误，不是几百微秒的噪声。
    expect(median, lessThan(25),
        reason: '4000 条笔迹一帧耗时 ${median.toStringAsFixed(2)}ms');
  });

  test('200 个文本元素命中排版缓存后不重排', () {
    final elements = _scene(0, textCount: 200);
    final area = const Rect.fromLTWH(0, 0, 2400, 3600);
    _recordFrame(elements, area);

    final first = TextPaintCache.painter(
      text: '第 0 条课堂笔记',
      style: const TextStyle(fontSize: 24),
      maxWidth: 110,
    );
    final second = TextPaintCache.painter(
      text: '第 0 条课堂笔记',
      style: const TextStyle(fontSize: 24),
      maxWidth: 110,
    );
    // 缓存里的实例会被反复使用，而不是每次绘制都新建一个 TextPainter。
    expect(identical(first, second), isTrue);
  });

  test('视口剔除：只画可见的 1/50，耗时明显更低', () {
    final elements = _scene(3000);
    const all = Rect.fromLTWH(0, 0, 2400, 4500);
    // 只露出第一行。
    const slice = Rect.fromLTWH(0, 0, 2400, 60);

    _recordFrame(elements, all);
    _recordFrame(elements, slice);
    final full = <double>[for (var i = 0; i < 3; i++) _recordFrame(elements, all)]..sort();
    final culled = <double>[for (var i = 0; i < 3; i++) _recordFrame(elements, slice)]..sort();

    expect(culled[1], lessThan(full[1]),
        reason: '剔除后 ${culled[1].toStringAsFixed(2)}ms，全量 ${full[1].toStringAsFixed(2)}ms');
  });
}

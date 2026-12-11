import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:wb_pro/model/element.dart';
import 'package:wb_pro/state/editor_controller.dart';

void main() {
  test('荧光笔创建时按画笔粗细放大，且不存压力', () {
    final controller = EditorController();
    final stroke = controller.createStroke(
      const <Offset>[Offset(0, 0), Offset(100, 0)],
      pressures: const <double>[0.9, 0.9],
      highlighter: true,
    );

    expect(stroke.highlighter, isTrue);
    expect(stroke.hasPressure, isFalse);
    // 默认 3 宽 → 13.5，但最小 14。
    expect(stroke.strokeWidth, 14);
  });

  test('普通笔迹不会被打上荧光标记', () {
    final controller = EditorController();
    final stroke = controller.createStroke(
      const <Offset>[Offset(0, 0), Offset(10, 0)],
    );
    expect(stroke.highlighter, isFalse);
    expect(stroke.strokeWidth, 3);
  });

  test('荧光标记能存进文档再读回来', () {
    final stroke = StrokeElement(
      id: 'el-1',
      frame: const Rect.fromLTWH(0, 0, 40, 18),
      points: const <Offset>[Offset(2, 9), Offset(38, 9)],
      color: const Color(0xFFFFE066),
      strokeWidth: 16,
      highlighter: true,
    );

    final back = WbElement.fromJson(stroke.toJson()) as StrokeElement;
    expect(back.highlighter, isTrue);
    expect(back.color, const Color(0xFFFFE066));
    expect(back.strokeWidth, 16);
    expect(back.points.length, 2);
  });

  test('旧文档没有 marker 字段时按普通笔迹读', () {
    final json = <String, Object?>{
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
    final stroke = WbElement.fromJson(json) as StrokeElement;
    expect(stroke.highlighter, isFalse);
  });
}

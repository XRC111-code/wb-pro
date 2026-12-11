import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:wb_pro/model/element.dart';
import 'package:wb_pro/model/ink_ops.dart';
import 'package:wb_pro/state/editor_controller.dart';

StrokeElement _line({
  String id = 's1',
  double rotation = 0,
  List<double> pressures = const <double>[],
  bool highlighter = false,
}) {
  final points = <Offset>[
    for (var x = 0; x <= 100; x++) Offset(x.toDouble(), 5),
  ];
  return StrokeElement(
    id: id,
    frame: const Rect.fromLTWH(0, 0, 100, 10),
    points: points,
    color: const Color(0xFF112233),
    strokeWidth: 2,
    pressures: pressures,
    highlighter: highlighter,
    rotation: rotation,
  );
}

List<Offset> _worldPoints(StrokeElement stroke) => <Offset>[
      for (final p in stroke.points) stroke.toWorld(p + stroke.frame.topLeft),
    ];

void main() {
  group('分区橡皮：splitStroke', () {
    test('擦中间断成两段，两边都在', () {
      final stroke = _line();
      final pieces = splitStroke(stroke, world: const Offset(50, 5), radius: 6);

      expect(pieces.length, 2);
      final left = _worldPoints(pieces[0]);
      final right = _worldPoints(pieces[1]);
      // 切口离圆心至少一个「半径 + 半个笔宽」，不会留下被擦掉的点。
      expect(left.last.dx, lessThan(50 - 6 + 0.01));
      expect(right.first.dx, greaterThan(50 + 6 - 0.01));
      // 两端各保留原来的起止点。
      expect(left.first.dx, closeTo(0, 0.01));
      expect(right.last.dx, closeTo(100, 0.01));
    });

    test('擦端点只截掉前面一小截', () {
      final stroke = _line();
      final pieces = splitStroke(stroke, world: const Offset(0, 5), radius: 6);

      expect(pieces.length, 1);
      expect(_worldPoints(pieces.first).first.dx, greaterThan(6));
      expect(_worldPoints(pieces.first).last.dx, closeTo(100, 0.01));
    });

    test('整个盖住时一段都不剩', () {
      final stroke = _line();
      expect(
        splitStroke(stroke, world: const Offset(50, 5), radius: 500),
        isEmpty,
      );
    });

    test('没碰到时原样返回同一个对象（避免无意义地换 id）', () {
      final stroke = _line();
      final pieces = splitStroke(stroke, world: const Offset(50, 400), radius: 8);
      expect(pieces.length, 1);
      expect(identical(pieces.first, stroke), isTrue);
    });

    test('切开后压力数组和点一一对应', () {
      final pressures = <double>[
        for (var i = 0; i <= 100; i++) 0.2 + 0.6 * (i / 100),
      ];
      final stroke = _line(pressures: pressures);
      final pieces = splitStroke(stroke, world: const Offset(50, 5), radius: 5);
      expect(pieces.length, 2);
      for (final piece in pieces) {
        expect(piece.pressures.length, piece.points.length);
        expect(piece.hasPressure, isTrue);
      }
    });

    test('旋转过的笔迹切开后世界位置不变', () {
      final stroke = _line(rotation: math.pi / 2);
      // 转 90° 后笔迹是一条竖线，x=50，y 从 -45 到 55；擦它的中点。
      final pieces = splitStroke(stroke, world: const Offset(50, 5), radius: 6);
      expect(pieces.length, 2);
      for (final piece in pieces) {
        // 新元素不再带旋转，点已经烘焙到世界坐标：包围盒必须是竖着的长条。
        expect(piece.frame.width, lessThan(piece.frame.height));
        expect(piece.rotation, 0);
      }
      final all = pieces.expand(_worldPoints).toList();
      final ys = all.map((p) => p.dy);
      // 原笔迹的 x 是 0..100，绕中心 (50,5) 转 90° 后落在 y 的 -45..55。
      expect(ys.reduce(math.min), lessThan(0));
      expect(ys.reduce(math.max), greaterThan(50));
    });

    test('荧光笔被擦开时保留荧光标记', () {
      final stroke = _line(highlighter: true);
      final pieces = splitStroke(stroke, world: const Offset(30, 5), radius: 5);
      expect(pieces.length, 2);
      expect(pieces.every((p) => p.highlighter), isTrue);
      expect(pieces.every((p) => p.color == const Color(0xFF112233)), isTrue);
    });
  });

  group('笔迹整理：inkToShape', () {
    test('直线保留首尾端点', () {
      final stroke = _line();
      final result = inkToShape(stroke, InkShape.line) as ArrowElement;

      expect(result.id, stroke.id);
      expect(result.endHead, isFalse);
      final start = result.start + result.frame.topLeft;
      final end = result.end + result.frame.topLeft;
      expect(start.dx, closeTo(0, 0.01));
      expect(start.dy, closeTo(5, 0.01));
      expect(end.dx, closeTo(100, 0.01));
      expect(end.dy, closeTo(5, 0.01));
    });

    test('箭头只在一端带头', () {
      final stroke = _line();
      final result = inkToShape(stroke, InkShape.arrow) as ArrowElement;
      expect(result.endHead, isTrue);
      expect(result.startHead, isFalse);
    });

    test('矩形按点的包围盒定框，描边颜色与线宽保留', () {
      final stroke = _line();
      final result = inkToShape(stroke, InkShape.rectangle) as ShapeElement;

      expect(result.shape, ShapeKind.rectangle);
      expect(result.stroke, stroke.color);
      expect(result.strokeWidth, stroke.strokeWidth);
      expect(result.cornerRadius, 0);
      // 宽 100、高 0 的线：点的包围盒先各留 0.5 的取样余量，再按半个笔宽
      // 外扩 —— 左右各 1.5。
      expect(result.frame.left, closeTo(-1.5, 0.01));
      expect(result.frame.width, closeTo(103, 0.01));
      expect(result.frame.height, greaterThanOrEqualTo(2));
    });

    test('椭圆用同一个框', () {
      final stroke = _line();
      final result = inkToShape(stroke, InkShape.ellipse) as ShapeElement;
      expect(result.shape, ShapeKind.ellipse);
    });

    test('整理保留透明度与可见性', () {
      final stroke = _line().copyWith(opacity: 0.5, visible: false);
      final result = inkToShape(stroke, InkShape.arrow);
      expect(result.opacity, 0.5);
      expect(result.visible, isFalse);
    });
  });

  group('控制器接入', () {
    test('擦一次笔迹后，撤销一步回到整条原笔迹', () {
      final controller = EditorController();
      controller.addElement(_line(), select: false);
      expect(controller.elements.length, 1);

      controller.beginGesture();
      controller.eraseAt(const Offset(50, 5), radius: 6);
      controller.endGesture();
      expect(controller.elements.length, 2);

      controller.undo();
      expect(controller.elements.length, 1);
      expect(controller.elements.single, isA<StrokeElement>());
      expect((controller.elements.single as StrokeElement).points.length, 101);
    });

    test('转换后元素数量不变，id 不变，撤销回到笔迹', () {
      final controller = EditorController();
      controller.addElement(_line());
      expect(controller.convertInk('s1', InkShape.ellipse), isTrue);

      expect(controller.elements.length, 1);
      expect(controller.elements.single.id, 's1');
      expect(controller.elements.single, isA<ShapeElement>());

      controller.undo();
      expect(controller.elements.single, isA<StrokeElement>());
    });

    test('非笔迹元素不能转换', () {
      final controller = EditorController();
      controller.addElement(
        TextElement(
          id: 't1',
          frame: const Rect.fromLTWH(0, 0, 100, 30),
          text: '标题',
          color: const Color(0xFF000000),
        ),
      );
      expect(controller.convertInk('t1', InkShape.rectangle), isFalse);
    });

    test('擦到形状时整条删除，并返回它的 id', () {
      final controller = EditorController();
      controller.addElement(ShapeElement(
        id: 'r1',
        frame: const Rect.fromLTWH(100, 100, 80, 60),
        shape: ShapeKind.rectangle,
        stroke: const Color(0xFF000000),
        strokeWidth: 2,
      ));
      final removed = controller.eraseAt(const Offset(100, 130), radius: 4);
      expect(removed, <String>{'r1'});
      expect(controller.elements, isEmpty);
    });
  });
}

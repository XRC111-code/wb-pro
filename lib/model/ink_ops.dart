import 'dart:math' as math;
import 'dart:ui';

import '../util/id.dart';
import 'element.dart';
import 'geometry.dart';

/// 笔迹整理的目标形状。
enum InkShape { line, arrow, rectangle, ellipse }

extension InkShapeLabel on InkShape {
  String get label => switch (this) {
        InkShape.line => '直线',
        InkShape.arrow => '箭头',
        InkShape.rectangle => '矩形',
        InkShape.ellipse => '椭圆',
      };
}

/// 把一条笔迹按「橡皮圆」切开，返回剩下的若干段。
///
/// 这是分区橡皮的核心：擦掉一笔的中间，剩下的两端必须都还在，而不是整条
/// 消失。返回空列表表示整条被擦掉，返回 `[stroke]` 表示这一下没碰到它。
///
/// 重采样是必要的。手写笔迹的采样点间距可以到十几二十个世界单位，直接按
/// 点判内外会切出参差不齐的缺口；先按 [radius] 的几分之一插值补点，切口
/// 才会干净。压力值一起线性插值，切口两侧的粗细是连续的。
List<StrokeElement> splitStroke(
  StrokeElement stroke, {
  required Offset world,
  required double radius,
  String Function()? newIdOf,
}) {
  if (stroke.points.isEmpty) return const <StrokeElement>[];

  // 先把点烘焙到世界坐标：旋转过的笔迹被切开后，每段各自重新定框，
  // 不再需要原来的 rotation。视觉位置不变，但元素本身变「正」了。
  final topLeft = stroke.frame.topLeft;
  final worldPoints = <Offset>[
    for (final p in stroke.points) stroke.toWorld(p + topLeft),
  ];
  final pressures = stroke.pressures;

  // 重采样。
  final step = math.max(0.4, radius * 0.22);
  final dense = <Offset>[];
  final densePressure = <double>[];
  for (var i = 0; i < worldPoints.length; i++) {
    dense.add(worldPoints[i]);
    densePressure.add(i < pressures.length ? pressures[i] : 1);
    if (i + 1 >= worldPoints.length) continue;
    final a = worldPoints[i];
    final b = worldPoints[i + 1];
    final distance = (b - a).distance;
    if (distance <= step) continue;
    final pieces = (distance / step).ceil();
    for (var k = 1; k < pieces; k++) {
      final t = k / pieces;
      dense.add(Offset.lerp(a, b, t)!);
      densePressure.add(_lerpPressure(
        i < pressures.length ? pressures[i] : 1,
        i + 1 < pressures.length ? pressures[i + 1] : 1,
        t,
      ));
    }
  }

  // 点到橡皮圆心的距离决定去留。加上半个笔宽：擦到笔迹边缘也该断开。
  final threshold = radius + stroke.strokeWidth / 2;
  final kept = <bool>[
    for (final p in dense) (p - world).distance > threshold,
  ];
  if (!kept.contains(false)) return <StrokeElement>[stroke];
  if (!kept.contains(true)) return const <StrokeElement>[];

  // 连续保留的点归为一段。相邻两段之间只有一个被擦掉的点，不会把
  // 一整条笔迹切成无数碎片 —— 那正是重采样要解决的问题。
  final segments = <_Segment>[];
  _Segment? current;
  for (var i = 0; i < dense.length; i++) {
    if (!kept[i]) {
      current = null;
      continue;
    }
    if (current == null) {
      current = _Segment()
        ..points.add(dense[i])
        ..pressures.add(densePressure[i]);
      segments.add(current);
    } else {
      current.points.add(dense[i]);
      current.pressures.add(densePressure[i]);
    }
  }

  final factory = newIdOf ?? () => newId('el');
  final result = <StrokeElement>[];
  for (final segment in segments) {
    // 切口边缘常留下两三个点的「碎屑」，短于 0.8 个世界单位就丢掉：
    // 留着会在笔迹旁边出现一个孤立的小圆点，看起来像脏污。
    if (_arcLength(segment.points) < 0.8) continue;
    result.add(_rebuilt(stroke, segment, factory()));
  }
  return result;
}

/// 把一条笔迹整理成规整图形。
///
/// 保留原 id、颜色、线宽和透明度：整理是「换一种画法」，不是新建一个元素，
/// 撤销一次就能回到原来的手写笔迹。
WbElement inkToShape(StrokeElement stroke, InkShape target) {
  final topLeft = stroke.frame.topLeft;
  final points = <Offset>[
    for (final p in stroke.points) stroke.toWorld(p + topLeft),
  ];
  if (points.isEmpty) return stroke;

  final pad = stroke.strokeWidth / 2;
  final first = points.first;
  final last = points.last;

  if (target == InkShape.line || target == InkShape.arrow) {
    final frame = ensureMinSize(rectFromPoints(first, last).inflate(pad), minSize: 1);
    return ArrowElement(
      id: stroke.id,
      frame: frame,
      start: first - frame.topLeft,
      end: last - frame.topLeft,
      stroke: stroke.color,
      strokeWidth: stroke.strokeWidth,
      endHead: target == InkShape.arrow,
      opacity: stroke.opacity,
      visible: stroke.visible,
      locked: stroke.locked,
    );
  }

  // 矩形 / 椭圆用「所有点的包围盒」而不是元素 frame：frame 已经为了
  // 描边外扩过一次，再外扩一次会让整理后的形状比手写时大一圈。
  var bounds = Rect.fromCircle(center: points.first, radius: 0.5);
  for (final p in points.skip(1)) {
    bounds = bounds.expandToInclude(Rect.fromCircle(center: p, radius: 0.5));
  }
  final frame = ensureMinSize(bounds.inflate(pad), minSize: 2);
  return ShapeElement(
    id: stroke.id,
    frame: frame,
    shape: target == InkShape.ellipse ? ShapeKind.ellipse : ShapeKind.rectangle,
    stroke: stroke.color,
    strokeWidth: stroke.strokeWidth,
    cornerRadius: 0,
    opacity: stroke.opacity,
    visible: stroke.visible,
    locked: stroke.locked,
  );
}

class _Segment {
  final List<Offset> points = <Offset>[];
  final List<double> pressures = <double>[];
}

double _lerpPressure(double a, double b, double t) => a + (b - a) * t;

double _arcLength(List<Offset> points) {
  var total = 0.0;
  for (var i = 1; i < points.length; i++) {
    total += (points[i] - points[i - 1]).distance;
  }
  return total;
}

StrokeElement _rebuilt(
  StrokeElement source,
  _Segment segment,
  String id,
) {
  var bounds = Rect.fromCircle(center: segment.points.first, radius: 0.5);
  for (final p in segment.points) {
    bounds = bounds.expandToInclude(Rect.fromCircle(center: p, radius: 0.5));
  }
  final frame = bounds.inflate(source.strokeWidth / 2 + 0.5);
  final usable = segment.pressures.length == segment.points.length &&
      segment.pressures.any((p) => p > 0.01);
  return StrokeElement(
    id: id,
    frame: frame,
    points: <Offset>[
      for (final p in segment.points) p - frame.topLeft,
    ],
    color: source.color,
    strokeWidth: source.strokeWidth,
    pressures: usable ? List<double>.unmodifiable(segment.pressures) : const <double>[],
    highlighter: source.highlighter,
    opacity: source.opacity,
    visible: source.visible,
    locked: source.locked,
  );
}

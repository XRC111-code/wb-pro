import 'dart:math' as math;
import 'dart:ui';

import 'rough.dart';

/// 压感笔迹的轮廓几何。
///
/// 等宽笔迹是一条 `stroke` 的路径，两端圆、中间一边粗。真人用笔不是这样：
/// 落笔重、收笔轻、转弯处变慢会变粗。所以有压力数据时改成**填充多边形**
/// —— 沿每个点向法线两侧各推一个「当时的半径」，左边一串、右边一串，围成
/// 一个封闭区域。
///
/// 没有压力数据时（鼠标、部分触屏）调用方不应该走这里：等宽描边比模拟出来
/// 的「假压感」更诚实。

/// 笔迹的渲染方式。
///
/// 两套算法并存而不是二选一：它们的手感真的是两种笔，写板书用「平滑」，
/// 圈重点用「墨迹」。风格存在每个笔迹里（而不是全局开关），所以同一页上
/// 可以既有水笔也有马克笔，跨机器打开也不会变形。
enum InkStyle {
  /// 中点二次贝塞尔平滑的中心线 + 等宽描边 / 压感轮廓。
  /// 线条圆润均匀，像中性笔。
  smooth,

  /// 变宽丝带：中心线两侧偏移成多边形，起笔渐入、收笔收锋，
  /// 轮廓用二次贝塞尔连，单次填充。像马克笔 / 板书笔。
  taper,
}

/// 压力 → 半径系数。
///
/// 不用 0..1 的线性映射：压力为 0 时如果半径也是 0，笔画中间会出现断点，
/// 看起来像虚线。留 0.42 的底，最细的地方仍然连贯。
double inkRadiusFactor(double pressure) {
  final p = pressure.isFinite ? pressure.clamp(0.0, 1.0) : 1.0;
  return 0.42 + 0.58 * p;
}

/// 生成压感笔迹的填充轮廓。
///
/// 返回的是闭合多边形的一圈点：左半侧正序，右半侧逆序。渲染侧连成 Path，
/// 导出侧连成 SVG 路径，两边用的是同一组数，不会出现「屏幕上有粗细变化、
/// 导出后变成等宽」。
///
/// [points] 与 [pressures] 按索引对应；压力数组可以比点短，缺的部分按 1
/// 处理（老文档、或采样时丢了几帧）。
List<Offset> inkContour(
  List<Offset> points,
  List<double> pressures,
  double width,
) {
  if (points.length < 2) return const <Offset>[];
  final base = math.max(width, 0.5) / 2;
  final n = points.length;
  final left = <Offset>[];
  final right = <Offset>[];
  for (var i = 0; i < n; i++) {
    final prev = points[i == 0 ? 0 : i - 1];
    final next = points[i == n - 1 ? n - 1 : i + 1];
    var tangent = next - prev;
    if (tangent.distance < 1e-6) tangent = const Offset(1, 0);
    final length = tangent.distance;
    final normal = Offset(-tangent.dy / length, tangent.dx / length);
    final radius = base * _pressureAt(pressures, i);
    left.add(points[i] + normal * radius);
    right.add(points[i] - normal * radius);
  }
  return <Offset>[...left, ...right.reversed];
}

Path inkOutlinePath(
  List<Offset> points,
  List<double> pressures,
  double width,
) {
  final path = Path();
  if (points.isEmpty) return path;
  if (points.length == 1) {
    final r = math.max(width, 0.5) / 2 * _pressureAt(pressures, 0);
    path.addOval(Rect.fromCircle(center: points.first, radius: r));
    return path;
  }
  final contour = inkContour(points, pressures, width);
  path.moveTo(contour.first.dx, contour.first.dy);
  for (var i = 1; i < contour.length; i++) {
    path.lineTo(contour[i].dx, contour[i].dy);
  }
  path.close();
  return path;
}

/// 两端的圆头半径，渲染时在首尾各画一个圆把平头补圆。
double inkCapRadius(List<double> pressures, int index, double width) =>
    math.max(width, 0.5) / 2 * _pressureAt(pressures, index);

double _pressureAt(List<double> pressures, int index) =>
    index < pressures.length ? inkRadiusFactor(pressures[index]) : 1.0;

// ── 墨迹（收锋）笔迹 ─────────────────────────────────────────────────────────
//
// 算法来自 ParkerEasiNote 的 drawInkStroke：把中心线两侧各偏移一个「当时的
// 半宽」，围成一条变宽的丝带，单次填充。和上面的压感轮廓相比，这里多了
// **收锋** —— 起笔 8% 从 62% 渐入、收笔 12% 收到 58%，所以即使没有压感
// 数据，一笔也有起落，不会写成一根等粗的线。

/// 抽稀阈值：相邻点距离小于 0.4 世界单位就合并。
///
/// 采样时已经按缩放去过重，但一笔写久了仍会攒下几千个点；渲染前再抽一次，
/// 计算量直接减半，肉眼分辨不出差别。
const double _kTaperSpacing = 0.4;

/// 收锋曲线。t 是「当前点在整条笔迹上的位置」，0 = 起笔，1 = 收笔。
double _taperAt(double t) {
  var taper = 1.0;
  if (t > 0.88) taper = 1 - ((t - 0.88) / 0.12) * 0.42;
  if (t < 0.08) taper *= 0.62 + (t / 0.08) * 0.38;
  return taper;
}

/// 原始压力值（0.08..1）。没有数据时取 0.5：墨迹笔哪怕用鼠标也要有笔锋。
double _rawPressure(List<double> pressures, int index) {
  if (index >= pressures.length) return 0.5;
  final p = pressures[index];
  if (!p.isFinite) return 0.5;
  return p.clamp(0.08, 1.0);
}

/// 抽稀 + 半宽 + 法线。Canvas 渲染和 SVG 导出共用这一份几何。
class TaperedInkGeometry {
  const TaperedInkGeometry(
      this.centers, this.halfWidths, this.normalsX, this.normalsY);

  final List<Offset> centers;
  final List<double> halfWidths;
  final List<double> normalsX;
  final List<double> normalsY;

  int get length => centers.length;

  Offset leftAt(int i) => Offset(
        centers[i].dx + normalsX[i] * halfWidths[i],
        centers[i].dy + normalsY[i] * halfWidths[i],
      );

  Offset rightAt(int i) => Offset(
        centers[i].dx - normalsX[i] * halfWidths[i],
        centers[i].dy - normalsY[i] * halfWidths[i],
      );
}

TaperedInkGeometry computeTaperedInk(
  List<Offset> points,
  List<double> pressures,
  double width,
) {
  final base = math.max(width, 0.8);
  final centers = <Offset>[points.first];
  final raw = <double>[_rawPressure(pressures, 0)];
  final minGap = _kTaperSpacing * _kTaperSpacing;
  for (var i = 1; i < points.length; i++) {
    final delta = points[i] - centers.last;
    if (delta.distanceSquared < minGap) {
      // 合并掉的点只更新末端压力：收笔处那一小段压力变化最明显。
      raw[raw.length - 1] = _rawPressure(pressures, i);
      continue;
    }
    centers.add(points[i]);
    raw.add(_rawPressure(pressures, i));
  }
  if (centers.length == 1) {
    centers.add(centers.first + const Offset(0.01, 0.01));
    raw.add(raw.first);
  }

  final n = centers.length;
  final half = List<double>.filled(n, 0.62);
  for (var j = 0; j < n; j++) {
    final t = j / (n - 1);
    final w = base * (0.42 + raw[j] * 0.78) * _taperAt(t);
    half[j] = math.max(0.62, w / 2);
  }

  final nx = List<double>.filled(n, 0);
  final ny = List<double>.filled(n, 0);
  for (var m = 0; m < n; m++) {
    final a = centers[math.max(0, m - 1)];
    final b = centers[math.min(n - 1, m + 1)];
    var vx = b.dx - a.dx;
    var vy = b.dy - a.dy;
    var len = math.sqrt(vx * vx + vy * vy);
    if (len < 1e-6) {
      vx = 1;
      vy = 0;
      len = 1;
    }
    nx[m] = -vy / len;
    ny[m] = vx / len;
  }
  return TaperedInkGeometry(centers, half, nx, ny);
}

/// 墨迹笔迹的填充路径（轮廓 + 两端圆帽）。
Path taperedInkPath(List<Offset> points, List<double> pressures, double width) {
  final path = Path();
  if (points.isEmpty) return path;
  final base = math.max(width, 0.8);
  if (points.length == 1) {
    final r = math.max(0.7, base * (0.35 + _rawPressure(pressures, 0) * 0.55));
    path.addOval(Rect.fromCircle(center: points.first, radius: r));
    return path;
  }

  final g = computeTaperedInk(points, pressures, width);
  final n = g.length;
  // 轮廓用「中点二次贝塞尔」闭合：相邻两点求中点作为段终点，原始点作
  // 控制点。直接对轮廓点连贝塞尔会在曲率大的地方过冲，边缘出现细小的
  // 波浪；中点法不会。
  final outline = <Offset>[
    for (var i = 0; i < n; i++) g.leftAt(i),
    for (var i = n - 1; i >= 0; i--) g.rightAt(i),
  ];
  path.addPath(smoothClosedPath(outline), Offset.zero);

  // 两端圆帽。起笔帽取后一点半径：落笔的第一帧还没写开，用首点半径会在
  // 起笔处鼓出一个明显的圆点。
  final startRadius = math.min(g.halfWidths[0], g.halfWidths[1] * 1.05);
  path.addOval(Rect.fromCircle(center: g.centers.first, radius: startRadius));
  path.addOval(
      Rect.fromCircle(center: g.centers.last, radius: g.halfWidths[n - 1]));
  return path;
}

/// 轮廓折线（不含两端的圆帽）。SVG 导出用：屏幕上是贝塞尔，SVG 里用足够
/// 密的折线近似，1 个世界单位的误差在放大 8 倍时也看不出来。
List<Offset> taperedInkOutlinePoints(
  TaperedInkGeometry g, {
  int stepsPerSegment = 6,
}) {
  final n = g.length;
  if (n < 2) return const <Offset>[];
  final pts = <Offset>[];

  void sampleSide(bool left) {
    Offset at(int i) => left ? g.leftAt(i) : g.rightAt(i);
    var prev = at(0);
    pts.add(prev);
    final indices = left
        ? <int>[for (var k = 1; k < n - 1; k++) k]
        : <int>[for (var k = n - 2; k > 0; k--) k];
    for (final k in indices) {
      final c = at(k);
      final next = at(left ? k + 1 : k - 1);
      final end = Offset((c.dx + next.dx) / 2, (c.dy + next.dy) / 2);
      for (var s = 1; s <= stepsPerSegment; s++) {
        pts.add(_quadratic(prev, c, end, s / stepsPerSegment));
      }
      prev = end;
    }
    pts.add(at(left ? n - 1 : 0));
  }

  sampleSide(true);
  sampleSide(false);
  return pts;
}

Offset _quadratic(Offset a, Offset b, Offset c, double t) {
  final u = 1 - t;
  return Offset(
    u * u * a.dx + 2 * u * t * b.dx + t * t * c.dx,
    u * u * a.dy + 2 * u * t * b.dy + t * t * c.dy,
  );
}

/// 两端圆帽的半径（SVG 单独画圆用）。
({double start, double end}) taperedInkCaps(TaperedInkGeometry g) {
  if (g.length < 2) {
    final r = g.length == 1 ? g.halfWidths[0] : 0.7;
    return (start: r, end: r);
  }
  return (
    start: math.min(g.halfWidths[0], g.halfWidths[1] * 1.05),
    end: g.halfWidths[g.length - 1],
  );
}

import 'dart:collection';

import 'package:flutter/painting.dart';

import '../model/element.dart';
import '../model/ink.dart';

/// 笔迹路径缓存。
///
/// 一条静止的笔迹每帧都会被重新「磨圆」一遍（几百个点做二次贝塞尔），
/// 而画面一帧里绝大多数笔迹都是静止的。缓存住按点列身份识别的 Path，
/// 只有正在画的那一条、以及被擦开/缩放过的那些会重建。
///
/// key 用点列表的 identityHashCode 而不是元素 id：元素是不可变的，任何
/// 改点操作都会产生新列表，身份变了缓存自然失效，不需要手工清理。
class StrokePathCache {
  StrokePathCache._();

  /// 512 条不够：一屏铺满笔迹的板书轻松上千条，缓存一直淘汰重建，等于
  /// 没缓存。2048 条 Path 的内存也就几 MB，比每帧重算一笔账划算得多。
  static const int _capacity = 2048;
  static final LinkedHashMap<int, _PathEntry> _strokes =
      LinkedHashMap<int, _PathEntry>();
  static final LinkedHashMap<int, _PathEntry> _outlines =
      LinkedHashMap<int, _PathEntry>();
  static final LinkedHashMap<int, _PathEntry> _tapered =
      LinkedHashMap<int, _PathEntry>();

  /// 等宽笔迹的描边路径。
  static Path strokePath(StrokeElement element) => _resolve(
        _strokes,
        element.points,
        element.pressures,
        element.strokeWidth,
        element.buildPath,
      );

  /// 压感笔迹的填充轮廓。
  static Path outlinePath(
    StrokeElement element,
    Path Function(List<Offset> points, List<double> pressures, double width) build,
  ) =>
      _resolve(
        _outlines,
        element.points,
        element.pressures,
        element.strokeWidth,
        () => build(element.points, element.pressures, element.strokeWidth),
      );

  /// 墨迹笔迹的丝带轮廓。
  static Path taperedPath(StrokeElement element) => _resolve(
        _tapered,
        element.points,
        element.pressures,
        element.strokeWidth,
        () => taperedInkPath(element.points, element.pressures, element.strokeWidth),
      );

  static Path _resolve(
    LinkedHashMap<int, _PathEntry> store,
    List<Offset> points,
    List<double> pressures,
    double width,
    Path Function() build,
  ) {
    final key = Object.hash(
      identityHashCode(points),
      identityHashCode(pressures),
      width,
    );
    final hit = store[key];
    if (hit != null &&
        identical(hit.points, points) &&
        identical(hit.pressures, pressures)) {
      return hit.path;
    }
    final path = build();
    store[key] = _PathEntry(path, points, pressures);
    if (store.length > _capacity) {
      store.remove(store.keys.first);
    }
    return path;
  }

  static void clear() {
    _strokes.clear();
    _outlines.clear();
    _tapered.clear();
  }
}

class _PathEntry {
  const _PathEntry(this.path, this.points, this.pressures);

  final Path path;
  final List<Offset> points;
  final List<double> pressures;
}

/// 文本排版缓存。
///
/// 每帧对每个文本元素重新 layout 一次是白板上最隐蔽的开销：文本越多越卡，
/// 但看起来「什么都没在动」。排版结果只由内容、样式和宽度决定，正好适合
/// 缓存。
///
/// 容量刻意压得比较小：一条排好的 paragraph 带着字体与断行结果，几十 KB
/// 起步，缓存几百条就是几十 MB。
class TextPaintCache {
  TextPaintCache._();

  static const int _capacity = 96;
  static final LinkedHashMap<_TextKey, TextPainter> _painters =
      LinkedHashMap<_TextKey, TextPainter>();

  static TextPainter painter({
    required String text,
    required TextStyle style,
    double? maxWidth,
    TextAlign align = TextAlign.left,
  }) {
    final key = _TextKey(text, style, maxWidth, align);
    final hit = _painters.remove(key);
    if (hit != null) {
      // 重新插到队尾：LRU 淘汰时先扔掉最久没用过的。
      _painters[key] = hit;
      return hit;
    }
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textAlign: align,
      textDirection: TextDirection.ltr,
      maxLines: null,
    )..layout(maxWidth: maxWidth ?? double.infinity);
    _painters[key] = painter;
    if (_painters.length > _capacity) {
      final oldest = _painters.keys.first;
      _painters.remove(oldest)?.dispose();
    }
    return painter;
  }

  static void clear() {
    for (final painter in _painters.values) {
      painter.dispose();
    }
    _painters.clear();
  }
}

class _TextKey {
  const _TextKey(this.text, this.style, this.maxWidth, this.align);

  final String text;
  final TextStyle style;
  final double? maxWidth;
  final TextAlign align;

  @override
  bool operator ==(Object other) =>
      other is _TextKey &&
      other.text == text &&
      other.style == style &&
      other.maxWidth == maxWidth &&
      other.align == align;

  @override
  int get hashCode => Object.hash(text, style, maxWidth, align);
}

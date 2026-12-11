import 'dart:ui';

import 'package:flutter/foundation.dart';

/// 激光笔尾迹上的一个采样点。
///
/// 位置是世界坐标：画面缩放平移时，尾迹必须黏在它指着的那个字上，而不是
/// 黏在屏幕上。宽度则相反 —— 激光笔是「屏幕上的指示器」，粗细不随缩放变。
class LaserPoint {
  const LaserPoint(this.position, this.bornAt);

  final Offset position;
  final Duration bornAt;
}

/// 激光笔尾迹。
///
/// 不进文档、不进撤销栈：它是一次讲解的临时痕迹，松开手就该消失。数据只
/// 保留最后一小段，随时间线性淡出。
class LaserTrail extends ChangeNotifier {
  LaserTrail({this.life = const Duration(milliseconds: 720)});

  /// 一个点从出现到完全消失的时间。
  final Duration life;

  final List<LaserPoint> _points = <LaserPoint>[];
  List<LaserPoint> get points => _points;

  /// 当前时刻。由驱动它的 Ticker 推进，绘制时用它算年龄。
  Duration now = Duration.zero;

  bool get isEmpty => _points.isEmpty;

  void add(Offset position, Duration at) {
    // 挪动不到 1 个世界单位就重复记点，只会让尾迹又粗又费。
    if (_points.isNotEmpty) {
      final last = _points.last.position;
      if ((position - last).distance < 0.8) return;
    }
    _points.add(LaserPoint(position, at));
    notifyListeners();
  }

  /// 丢掉过期的点。返回是否还有剩余（没有就可以停掉 Ticker 了）。
  bool tick(Duration at) {
    now = at;
    final had = _points.isNotEmpty;
    _points.removeWhere((point) => at - point.bornAt > life);
    if (had) notifyListeners();
    return _points.isNotEmpty;
  }

  /// 0（完全消失）到 1（刚画上去）。
  double opacityAt(LaserPoint point, [Duration? at]) {
    final elapsed = ((at ?? now) - point.bornAt).inMicroseconds;
    final total = life.inMicroseconds;
    if (total <= 0) return 0;
    return (1 - elapsed / total).clamp(0.0, 1.0);
  }

  void clear() {
    if (_points.isEmpty) return;
    _points.clear();
    notifyListeners();
  }
}

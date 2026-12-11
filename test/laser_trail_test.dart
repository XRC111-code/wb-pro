import 'package:flutter_test/flutter_test.dart';
import 'package:wb_pro/state/laser_trail.dart';

void main() {
  test('尾迹随时间淡出，过了寿命才消失', () {
    final trail = LaserTrail(life: const Duration(milliseconds: 600));

    trail.add(Offset.zero, Duration.zero);
    trail.add(const Offset(10, 0), const Duration(milliseconds: 100));
    expect(trail.points.length, 2);

    // 300ms：两个点都还在，第一个已经淡了一半。
    expect(trail.tick(const Duration(milliseconds: 300)), isTrue);
    expect(trail.points.length, 2);
    expect(trail.opacityAt(trail.points.first, const Duration(milliseconds: 300)),
        closeTo(0.5, 0.01));

    // 620ms：第一个点过期，第二个还在（bornAt 100）。
    expect(trail.tick(const Duration(milliseconds: 620)), isTrue);
    expect(trail.points.length, 1);

    // 800ms：全部过期。
    expect(trail.tick(const Duration(milliseconds: 800)), isFalse);
    expect(trail.points, isEmpty);
  });

  test('原地抖动不会堆点', () {
    final trail = LaserTrail();
    trail.add(const Offset(5, 5), Duration.zero);
    trail.add(const Offset(5.2, 5.1), Duration.zero);
    trail.add(const Offset(5.4, 5.2), Duration.zero);
    expect(trail.points.length, 1);
  });

  test('clear 清空且不残留', () {
    final trail = LaserTrail();
    trail.add(const Offset(1, 2), Duration.zero);
    trail.clear();
    expect(trail.isEmpty, isTrue);
  });
}

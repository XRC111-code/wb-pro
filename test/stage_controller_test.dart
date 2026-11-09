import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wb_pro/model/stage_frame.dart';
import 'package:wb_pro/services/stage_source.dart';
import 'package:wb_pro/state/stage_controller.dart';
import 'package:wb_pro/ui/stage_view.dart';

/// 1×1 的透明 PNG。够小，但所有解码路径都认它。
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _FakeSource implements StageSource {
  _FakeSource({
    this.startError,
    this.captureError,
    this.cameras = 1,
  });

  final Object? startError;
  final Object? captureError;
  final int cameras;

  bool started = false;
  bool stopped = false;
  int captures = 0;
  int switches = 0;

  @override
  String get label => '假摄像头';

  @override
  double get aspectRatio => 4 / 3;

  @override
  bool get canSwitch => cameras > 1;

  @override
  Future<void> start() async {
    if (startError != null) throw startError!;
    started = true;
  }

  @override
  Future<void> stop() async {
    stopped = true;
  }

  @override
  Future<Uint8List> capture() async {
    captures++;
    if (captureError != null) throw captureError!;
    return _png;
  }

  @override
  Future<void> switchCamera() async {
    switches++;
  }

  @override
  Widget buildPreview(BuildContext context) => const ColoredBox(color: Colors.black);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('StageController 启停', () {
    test('start 之后进入 live', () async {
      final source = _FakeSource();
      final controller = StageController(sourceFactory: () => source);

      expect(controller.status, StageStatus.idle);
      await controller.start();

      expect(controller.status, StageStatus.live);
      expect(source.started, isTrue);
      controller.dispose();
    });

    test('平台不支持时给出 unsupported，文案不冒英文异常', () async {
      final controller = StageController(
        sourceFactory: () => _FakeSource(
          startError: const StageException('这个系统还没有摄像头实现', unsupported: true),
        ),
      );
      await controller.start();

      expect(controller.status, StageStatus.error);
      expect(controller.isUnsupported, isTrue);
      expect(controller.errorMessage, '这个系统还没有摄像头实现');
      controller.dispose();
    });

    test('插件缺失之类的意外异常也落到 error，而不是把界面留在转圈', () async {
      final controller = StageController(
        sourceFactory: () => _FakeSource(startError: StateError('MissingPluginException')),
      );
      await controller.start();

      expect(controller.status, StageStatus.error);
      expect(controller.isUnsupported, isFalse);
      expect(controller.errorMessage, contains('摄像头打不开'));
      controller.dispose();
    });

    test('stop 回到 idle 并关掉源', () async {
      final source = _FakeSource();
      final controller = StageController(sourceFactory: () => source);
      await controller.start();
      await controller.stop();

      expect(controller.status, StageStatus.idle);
      expect(source.stopped, isTrue);
      controller.dispose();
    });

    test('重试会重建源并清掉上一次的错误', () async {
      final controller = StageController(
        sourceFactory: () => _FakeSource(startError: const StageException('没找到摄像头')),
      );
      await controller.start();
      expect(controller.status, StageStatus.error);
      await controller.retry();
      expect(controller.status, StageStatus.error);
      expect(controller.errorMessage, '没找到摄像头');
      controller.dispose();
    });
  });

  group('StageController 冻结与变换', () {
    test('冻结后拿到静帧，继续之后清掉', () async {
      final source = _FakeSource();
      final controller = StageController(sourceFactory: () => source);
      await controller.start();

      await controller.freeze();
      expect(controller.status, StageStatus.frozen);
      expect(controller.frozenBytes, isNotNull);

      controller.resume();
      expect(controller.status, StageStatus.live);
      expect(controller.frozenBytes, isNull);
      controller.dispose();
    });

    test('没取景时冻结不动状态', () async {
      final controller = StageController(sourceFactory: _FakeSource.new);
      await controller.freeze();
      expect(controller.status, StageStatus.idle);
      controller.dispose();
    });

    test('抓拍失败时留在 live，只记一条错误', () async {
      final source = _FakeSource(captureError: const StageException('抓拍失败：设备忙'));
      final controller = StageController(sourceFactory: () => source);
      await controller.start();

      await controller.freeze();
      expect(controller.status, StageStatus.live);
      expect(controller.errorMessage, contains('设备忙'));
      controller.dispose();
    });

    test('旋转四次回到原位，镜像可以来回切', () async {
      final controller = StageController(sourceFactory: _FakeSource.new);
      controller.rotate();
      expect(controller.quarterTurns, 1);
      controller.rotate();
      controller.rotate();
      controller.rotate();
      expect(controller.quarterTurns, 0);

      controller.toggleMirror();
      expect(controller.mirrored, isTrue);
      controller.toggleMirror();
      expect(controller.mirrored, isFalse);
      controller.dispose();
    });
  });

  group('StageController 抓拍', () {
    test('冻结状态下复用静帧，不再跟摄像头要一帧', () async {
      final source = _FakeSource();
      final controller = StageController(sourceFactory: () => source);
      await controller.start();
      await controller.freeze();
      final before = source.captures;

      final shot = await controller.shoot();

      expect(source.captures, before);
      expect(shot, isNotNull);
      expect(controller.shotCount, 1);
      controller.dispose();
    });

    test('取景状态下现抓一帧', () async {
      final source = _FakeSource();
      final controller = StageController(sourceFactory: () => source);
      await controller.start();

      final shot = await controller.shoot();

      expect(source.captures, 1);
      expect(shot!.size, const Size(1, 1));
      controller.dispose();
    });

    test('没开摄像头时抓拍返回 null，不抛异常', () async {
      final controller = StageController(sourceFactory: _FakeSource.new);
      expect(await controller.shoot(), isNull);
      controller.dispose();
    });
  });

  group('StageView', () {
    testWidgets('取景时显示工具条，抓拍会回调', (tester) async {
      final source = _FakeSource(cameras: 2);
      final controller = StageController(sourceFactory: () => source);
      final shots = <StageShot>[];

      await tester.pumpWidget(
        MaterialApp(
          home: StageView(
            controller: controller,
            onClose: () {},
            onCapture: (shot) async => shots.add(shot),
            onAnnotate: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('视频展台'), findsOneWidget);
      expect(find.text('抓拍到画布'), findsOneWidget);
      expect(find.text('边看边圈'), findsOneWidget);
      expect(find.text('假摄像头'), findsOneWidget);

      // 抓拍要真的解一次 PNG，图片解码是引擎线程上的活，必须在 runAsync
      // 里等，否则假时钟会把它永远挂起。
      await tester.runAsync(() async {
        await tester.tap(find.text('抓拍到画布'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();

      expect(shots, hasLength(1));
      controller.dispose();
    });

    testWidgets('「边看边圈」按钮和 A 键都走 onAnnotate', (tester) async {
      final controller = StageController(sourceFactory: _FakeSource.new);
      var annotated = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: StageView(
            controller: controller,
            onClose: () {},
            onCapture: (_) async {},
            onAnnotate: () => annotated++,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('边看边圈'));
      await tester.pump();
      expect(annotated, 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      expect(annotated, 2);

      controller.dispose();
    });

    testWidgets('Esc 能退出展台', (tester) async {
      final controller = StageController(sourceFactory: _FakeSource.new);
      var closed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: StageView(
            controller: controller,
            onClose: () => closed = true,
            onCapture: (_) async {},
            onAnnotate: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      expect(closed, isTrue);
      controller.dispose();
    });

    testWidgets('打不开时显示错误卡片和重试按钮', (tester) async {
      final controller = StageController(
        sourceFactory: () => _FakeSource(
          startError: const StageException('这个系统还没有摄像头实现', unsupported: true),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: StageView(
            controller: controller,
            onClose: () {},
            onCapture: (_) async {},
            onAnnotate: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('这里打不开摄像头'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('返回画布'), findsOneWidget);
      expect(find.text('抓拍到画布'), findsNothing);
      controller.dispose();
    });
  });
}

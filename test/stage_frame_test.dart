import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:wb_pro/model/stage_frame.dart';

/// 画一张 [width]×[height] 的图并编码成 PNG，用来当「摄像头抓回来的原始帧」。
Future<Uint8List> _sampleFrame(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF3366CC),
  );
  // 左上角点一块深色，转 90° 之后能看出方向是不是真的变了。
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width / 2, height / 2),
    ui.Paint()..color = const ui.Color(0xFFFFCC00),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<ui.Image> _decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  codec.dispose();
  return frame.image;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('rotatedStageSize', () {
    test('转 0 次和 2 次保持原样', () {
      expect(rotatedStageSize(const ui.Size(4, 2), 0), const ui.Size(4, 2));
      expect(rotatedStageSize(const ui.Size(4, 2), 2), const ui.Size(4, 2));
      expect(rotatedStageSize(const ui.Size(4, 2), 4), const ui.Size(4, 2));
    });

    test('转 1 次和 3 次宽高互换', () {
      expect(rotatedStageSize(const ui.Size(4, 2), 1), const ui.Size(2, 4));
      expect(rotatedStageSize(const ui.Size(4, 2), 3), const ui.Size(2, 4));
    });
  });

  group('composeStageShot', () {
    test('不转不镜像时原样返回字节，不做一次无谓的转码', () async {
      final source = await _sampleFrame(4, 2);
      final shot = await composeStageShot(source, quarterTurns: 0, mirrored: false);
      expect(identical(shot.bytes, source), isTrue);
      expect(shot.size, const ui.Size(4, 2));
    });

    test('转 90° 之后宽高互换', () async {
      final source = await _sampleFrame(40, 20);
      final shot = await composeStageShot(source, quarterTurns: 1, mirrored: false);
      expect(shot.size, const ui.Size(20, 40));

      final image = await _decode(shot.bytes);
      expect(image.width, 20);
      expect(image.height, 40);
      image.dispose();
    });

    test('转 90° 真的把左上角挪到了右上角', () async {
      final source = await _sampleFrame(40, 20);
      final shot = await composeStageShot(source, quarterTurns: 1, mirrored: false);
      final image = await _decode(shot.bytes);
      final data = await image.toByteData();
      final pixels = data!.buffer.asUint8List();
      final width = image.width;

      // 原图左上角那块黄色，顺时针转 90° 后应该落在右上角。
      int argbAt(int x, int y) {
        final offset = (y * width + x) * 4;
        return (pixels[offset + 3] << 24) |
            (pixels[offset] << 16) |
            (pixels[offset + 1] << 8) |
            pixels[offset + 2];
      }

      // 原图 x<20 / y<10 是黄色。顺时针转 90° 后，(x, y) 落到 (h-1-y, x)。
      expect(argbAt(17, 5), 0xFFFFCC00);
      expect(argbAt(2, 35), 0xFF3366CC);
      image.dispose();
    });

    test('镜像不改宽高，只左右翻面', () async {
      final source = await _sampleFrame(40, 20);
      final shot = await composeStageShot(source, quarterTurns: 0, mirrored: true);
      expect(shot.size, const ui.Size(40, 20));

      final image = await _decode(shot.bytes);
      final data = await image.toByteData();
      final pixels = data!.buffer.asUint8List();
      int argbAt(int x, int y) {
        final offset = (y * image.width + x) * 4;
        return (pixels[offset + 3] << 24) |
            (pixels[offset] << 16) |
            (pixels[offset + 1] << 8) |
            pixels[offset + 2];
      }

      // 原图 x<20 是黄色，(x, y) 翻到 (w-1-x, y)。
      expect(argbAt(34, 2), 0xFFFFCC00);
      expect(argbAt(4, 17), 0xFF3366CC);
      image.dispose();
    });

    test('旋转加镜像可以同时生效', () async {
      final source = await _sampleFrame(40, 20);
      final shot = await composeStageShot(source, quarterTurns: 3, mirrored: true);
      expect(shot.size, const ui.Size(20, 40));
      expect(shot.bytes.length, greaterThan(20));
    });

    test('坏字节抛异常而不是返回一张空图', () async {
      expect(
        () => composeStageShot(Uint8List.fromList(<int>[1, 2, 3]), quarterTurns: 1, mirrored: false),
        throwsA(anything),
      );
    });
  });

  group('stagePreviewAspect', () {
    test('横向桌面：不转就是摄像头比例，转一次取倒数', () {
      expect(
        stagePreviewAspect(cameraAspect: 16 / 9, portrait: false, quarterTurns: 0),
        closeTo(16 / 9, 1e-9),
      );
      expect(
        stagePreviewAspect(cameraAspect: 16 / 9, portrait: false, quarterTurns: 1),
        closeTo(9 / 16, 1e-9),
      );
      expect(
        stagePreviewAspect(cameraAspect: 16 / 9, portrait: false, quarterTurns: 2),
        closeTo(16 / 9, 1e-9),
      );
    });

    test('Android 竖屏：摄像头给的横向帧要先倒过来', () {
      // 摄像头报 4:3，竖屏下 CameraPreview 自己会显示成 3:4；底图必须一致，
      // 否则画面被拉扁，圈和字整体错位。
      expect(
        stagePreviewAspect(cameraAspect: 4 / 3, portrait: true, quarterTurns: 0),
        closeTo(3 / 4, 1e-9),
      );
      expect(
        stagePreviewAspect(cameraAspect: 4 / 3, portrait: true, quarterTurns: 1),
        closeTo(4 / 3, 1e-9),
      );
    });

    test('非法比例退回 4:3，不把 NaN 传到布局里', () {
      expect(
        stagePreviewAspect(cameraAspect: 0, portrait: false, quarterTurns: 0),
        closeTo(4 / 3, 1e-9),
      );
      expect(
        stagePreviewAspect(cameraAspect: double.nan, portrait: false, quarterTurns: 0),
        closeTo(4 / 3, 1e-9),
      );
    });
  });

  group('stageBackdropRect', () {
    test('宽视口里放 4:3 画面：高度顶满，左右留白', () {
      // 先按宽算出来是 1200×900，超出 600 的高度，改成按高铺满 →
      // 800×600，左右各留 200。留白比裁边好：裁掉的是课本的边角。
      final rect = stageBackdropRect(
        area: const ui.Rect.fromLTWH(0, 0, 1200, 600),
        aspectRatio: 4 / 3,
      );
      expect(rect.width, closeTo(800, 1e-9));
      expect(rect.height, closeTo(600, 1e-9));
      expect(rect.left, closeTo(200, 1e-9));
    });

    test('画面永远完整放进区域，不裁边', () {
      const area = ui.Rect.fromLTWH(100, 50, 800, 600);
      for (final aspect in <double>[4 / 3, 16 / 9, 9 / 16, 1]) {
        final rect = stageBackdropRect(area: area, aspectRatio: aspect);
        expect(rect.width, lessThanOrEqualTo(area.width + 1e-6));
        expect(rect.height, lessThanOrEqualTo(area.height + 1e-6));
        expect(rect.center.dx, closeTo(area.center.dx, 1e-6));
        expect(rect.center.dy, closeTo(area.center.dy, 1e-6));
        expect(rect.width / rect.height, closeTo(aspect, 1e-6));
      }
    });

    test('空区域原样返回，不让零尺寸进布局', () {
      const empty = ui.Rect.fromLTWH(10, 10, 0, 0);
      expect(stageBackdropRect(area: empty, aspectRatio: 4 / 3), empty);
    });
  });

  group('stageTargetArea', () {
    test('空文档就用当前视口', () {
      const visible = ui.Rect.fromLTWH(-400, -300, 800, 600);
      expect(stageTargetArea(visible: visible, content: null), visible);
    });

    test('有内容时排到右边，宽高各留出一点边距', () {
      const visible = ui.Rect.fromLTWH(0, 0, 1000, 800);
      const content = ui.Rect.fromLTWH(0, 0, 400, 300);
      final area = stageTargetArea(visible: visible, content: content);
      expect(area.width, closeTo(860, 1e-9));
      expect(area.height, closeTo(688, 1e-9));
      // 左边缘在内容右边再留一屏 6% 的空隙。
      expect(area.left, closeTo(400 + 60, 1e-9));
      expect(area.center.dy, closeTo(content.center.dy, 1e-9));
    });
  });
}

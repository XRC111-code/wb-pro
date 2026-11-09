import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Offset, Rect, Size;

/// 展台抓拍的结果：已经按「所见即所得」转正的 PNG，以及它的像素尺寸。
class StageShot {
  const StageShot({required this.bytes, required this.size});

  final Uint8List bytes;
  final Size size;
}

/// 转 90° 之后的长宽。转奇数次宽高互换，偶数次原样返回。
Size rotatedStageSize(Size size, int quarterTurns) {
  final turns = quarterTurns % 4;
  return turns.isOdd ? Size(size.height, size.width) : size;
}

/// 画面显示时的宽高比。
///
/// Android 竖屏下摄像头给的是横向帧，`CameraPreview` 自己会把比例倒过来；
/// 底图必须跟它用同一套算法，否则画面被拉伸、圈和字对不上。旋转按奇偶
/// 再倒一次。
double stagePreviewAspect({
  required double cameraAspect,
  required bool portrait,
  required int quarterTurns,
}) {
  final base = portrait ? 1 / cameraAspect : cameraAspect;
  final aspect = quarterTurns.isOdd ? 1 / base : base;
  return aspect.isFinite && aspect > 0 ? aspect : 4 / 3;
}

/// 画面在画布世界坐标里占的矩形：按比例完整放进 [area]，居中。
///
/// 用「完整放进」而不是「铺满裁边」：边看边圈时最怕的是看不全 —— 书本的
/// 边角被裁掉，老师就得反复挪摄像头。
Rect stageBackdropRect({required Rect area, required double aspectRatio}) {
  if (area.isEmpty || !aspectRatio.isFinite || aspectRatio <= 0) return area;
  var width = area.width;
  var height = width / aspectRatio;
  if (height > area.height) {
    height = area.height;
    width = height * aspectRatio;
  }
  return Rect.fromCenter(center: area.center, width: width, height: height);
}

/// 下一张画面该落在哪块区域。
///
/// 空白文档就用当前视口；已经有内容就排到内容右边一屏的位置 —— 把画面直接
/// 盖在旧笔记上，旧笔迹会浮在课本上，看不清也没法讲。排在旁边，批注完就是
/// 文档流里新的一页。
Rect stageTargetArea({required Rect visible, required Rect? content}) {
  if (content == null || content.isEmpty || visible.isEmpty) return visible;
  // 一屏的 86%：留出一点边距，画面不至于顶到屏幕边。
  final width = visible.width * 0.86;
  final height = visible.height * 0.86;
  final gap = visible.width * 0.06;
  return Rect.fromCenter(
    center: Offset(content.right + gap + width / 2, content.center.dy),
    width: width,
    height: height,
  );
}

/// 把摄像头抓到的原始帧转成「屏幕上看到的那个方向」。
///
/// 展台场景里旋转和镜像是给老师看的：桌子上的书是横着的，就转 90°；摄像头
/// 装反了或者想对着镜子讲，就镜像。抓拍必须跟着这些设置走，否则老师在屏幕上
/// 摆正了再抓拍，插进画布还是歪的——那是最容易挨骂的一种不一致。
///
/// 旋转和镜像都只作用在像素上，不进文档结构：[ImageElement] 只认字节，文档里
/// 不该多出一层「这个图当时转了 90°」的状态。
Future<StageShot> composeStageShot(
  Uint8List source, {
  required int quarterTurns,
  required bool mirrored,
}) async {
  final codec = await ui.instantiateImageCodec(source);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  try {
    final turns = quarterTurns % 4;
    final target = rotatedStageSize(
      Size(image.width.toDouble(), image.height.toDouble()),
      turns,
    );

    // 快路径：不转也不镜像，直接交回原始字节。摄像头给的多半已经是 JPEG，
    // 转一道 PNG 只会让文档大一截。
    if (turns == 0 && !mirrored) {
      return StageShot(bytes: source, size: target);
    }

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.translate(target.width / 2, target.height / 2);
    if (turns != 0) canvas.rotate(turns * math.pi / 2);
    if (mirrored) canvas.scale(-1, 1);
    canvas.drawImage(
      image,
      Offset(-image.width / 2, -image.height / 2),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );

    final picture = recorder.endRecording();
    final output = await picture.toImage(
      target.width.round().clamp(1, 8192),
      target.height.round().clamp(1, 8192),
    );
    final data = await output.toByteData(format: ui.ImageByteFormat.png);
    picture.dispose();
    output.dispose();
    if (data == null) {
      return StageShot(bytes: source, size: target);
    }
    return StageShot(bytes: data.buffer.asUint8List(), size: target);
  } finally {
    image.dispose();
    codec.dispose();
  }
}

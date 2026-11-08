import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Offset, Size;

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

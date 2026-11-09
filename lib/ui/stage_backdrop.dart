import 'package:flutter/material.dart' hide Viewport;

import '../state/stage_controller.dart';
import '../state/viewport.dart';

/// 边看边圈时垫在画布最底下的实时画面。
///
/// 底图是 widget 而不是画进 `CustomPainter`：`CameraPreview` 底下是一张
/// texture，引擎直接把帧贴在 GPU 上，零拷贝；先抓成图片再画，每一帧都要
/// 走一趟解码，延迟和 CPU 都扛不住，圈完字已经挪位了。
///
/// 位置由世界坐标里的 [frame] 决定，跟着画布的缩放平移一起走 —— 这是
/// 「圈不会飘」的全部原因：笔迹和画面用的是同一套坐标。
class StageBackdrop extends StatelessWidget {
  const StageBackdrop({
    super.key,
    required this.controller,
    required this.viewport,
    required this.frame,
  });

  final StageController controller;
  final Viewport viewport;

  /// 画面在画布世界坐标里占的矩形。
  final Rect frame;

  /// 画面以外的地方。深色而不是白：投影仪上白边比黑边刺眼，而且白底会把
  /// 注意从画面上拉走。
  static const Color gutter = Color(0xFF0A0B0D);

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedBuilder(
          // 视口变了要跟着走，冻结/继续变了要换画面：两个都听。
          animation: Listenable.merge(<Listenable>[viewport, controller]),
          builder: (context, _) {
            return Stack(
              children: <Widget>[
                const Positioned.fill(child: ColoredBox(color: gutter)),
                Positioned.fromRect(
                  rect: viewport.rectToScreen(frame),
                  child: _surface(context),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _surface(BuildContext context) {
    final frozen = controller.frozenBytes;
    final Widget picture = controller.status == StageStatus.frozen && frozen != null
        ? Image.memory(frozen, fit: BoxFit.fill, gaplessPlayback: true)
        : controller.source?.buildPreview(context) ??
            const ColoredBox(color: Color(0xFF141518));

    // 框的比例是按旋转后的画面算的（见 stagePreviewAspect），所以这里的
    // RotatedBox 拿到的约束正好等于画面原始比例，不会有黑边。
    return ClipRect(
      child: ColoredBox(
        color: const Color(0xFF141518),
        child: RotatedBox(
          quarterTurns: controller.quarterTurns,
          child: Transform.scale(
            scaleX: controller.mirrored ? -1 : 1,
            child: picture,
          ),
        ),
      ),
    );
  }
}

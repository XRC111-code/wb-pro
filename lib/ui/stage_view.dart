import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../model/stage_frame.dart';
import '../state/stage_controller.dart';
import 'theme.dart';

/// 全屏视频展台。
///
/// 为什么是「全屏」而不是画布上的一个小窗：展台是给别人看的东西——老师把
/// 课本摊在摄像头下面，全班看的是这块屏幕。一个小窗既看不清字，又要和图层
/// 面板、属性面板抢位置。讲完这一页、抓进画布，再退回画布去批注。
class StageView extends StatefulWidget {
  const StageView({
    super.key,
    required this.controller,
    required this.onClose,
    required this.onCapture,
    required this.onAnnotate,
  });

  final StageController controller;
  final VoidCallback onClose;
  final Future<void> Function(StageShot shot) onCapture;

  /// 切到「边看边圈」：退出全屏，但摄像头不关，画面变成画布底图。
  final VoidCallback onAnnotate;

  @override
  State<StageView> createState() => _StageViewState();
}

class _StageViewState extends State<StageView> {
  bool _capturing = false;
  String? _toast;
  final FocusNode _focus = FocusNode(debugLabel: 'stage');

  StageController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.start();
    // 画布那边已经有一个 autofocus 的 Focus，同级的 autofocus 抢不过它：
    // 不显式要一次焦点，Esc / 空格 会全部落到画布上，展台关不掉。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _shoot() async {
    if (_capturing) return;
    setState(() => _capturing = true);
    final shot = await _controller.shoot();
    if (!mounted) return;
    setState(() => _capturing = false);
    if (shot == null) return;
    await widget.onCapture(shot);
    if (!mounted) return;
    setState(() => _toast = '已插入画布');
    // 提示只是确认一下动作发生了，不需要用户点掉。
    Future<void>.delayed(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  void _toggleFreeze() {
    if (_controller.status == StageStatus.frozen) {
      _controller.resume();
    } else {
      _controller.freeze();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final live = _controller.status == StageStatus.live ||
            _controller.status == StageStatus.frozen;
        return ColoredBox(
          color: const Color(0xFF0A0B0D),
          child: SafeArea(
            child: CallbackShortcuts(
              bindings: <ShortcutActivator, VoidCallback>{
                const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
                const SingleActivator(LogicalKeyboardKey.space): _toggleFreeze,
                const SingleActivator(LogicalKeyboardKey.keyR):
                    _controller.rotate,
                const SingleActivator(LogicalKeyboardKey.keyM):
                    _controller.toggleMirror,
                const SingleActivator(LogicalKeyboardKey.keyA):
                    widget.onAnnotate,
                const SingleActivator(LogicalKeyboardKey.enter): _shoot,
              },
              child: Focus(
                focusNode: _focus,
                autofocus: true,
                child: Stack(
                  children: <Widget>[
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 68, 24, 104),
                        child: _body(context),
                      ),
                    ),
                    Positioned(top: 10, left: 16, right: 16, child: _header()),
                    if (live)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 18,
                        child: Center(child: _toolbar(context)),
                      ),
                    if (_toast != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 96,
                        child: Center(child: _toastChip(_toast!)),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _body(BuildContext context) {
    switch (_controller.status) {
      case StageStatus.idle:
      case StageStatus.starting:
        return const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54),
              ),
              SizedBox(height: 14),
              Text('正在打开摄像头…', style: TextStyle(color: Colors.white54, fontSize: 13)),
            ],
          ),
        );
      case StageStatus.error:
        return _errorCard(context);
      case StageStatus.live:
      case StageStatus.frozen:
        return _frame(context);
    }
  }

  Widget _frame(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = _fitSize(constraints.biggest);
        final preview = _controller.status == StageStatus.frozen
            ? Image.memory(
                _controller.frozenBytes!,
                fit: BoxFit.fill,
                gaplessPlayback: true,
              )
            : _controller.source?.buildPreview(context) ??
                const ColoredBox(color: Color(0xFF141518));
        return Center(
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: RotatedBox(
                quarterTurns: _controller.quarterTurns,
                child: Transform.scale(
                  scaleX: _controller.mirrored ? -1 : 1,
                  child: preview,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 算出画面在可用区域里的尺寸：按宽铺满，超出高度就反过来按高铺满。
  ///
  /// 旋转是奇数个 90° 时宽高互换。Android 竖屏下摄像头给的是横向的帧，
  /// 这里跟着 [CameraPreview] 的约定把比例倒过来。
  Size _fitSize(Size available) {
    final raw = _controller.source?.aspectRatio ?? 4 / 3;
    final portrait = defaultTargetPlatform == TargetPlatform.android &&
        MediaQuery.orientationOf(context) == Orientation.portrait;
    final base = portrait ? 1 / raw : raw;
    final aspect = _controller.quarterTurns.isOdd ? 1 / base : base;

    final maxWidth = available.width.isFinite ? available.width : 960.0;
    final maxHeight = available.height.isFinite ? available.height : 540.0;
    var width = maxWidth;
    var height = width / aspect;
    if (height > maxHeight) {
      height = maxHeight;
      width = height * aspect;
    }
    return Size(width, height);
  }

  Widget _header() {
    final label = _controller.source?.label ?? '';
    return Row(
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(999),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.videocam, size: 15, color: Colors.white70),
              SizedBox(width: 6),
              Text(
                '视频展台',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        if (label.isNotEmpty) ...<Widget>[
          const SizedBox(width: 8),
          Text(label, style: const TextStyle(color: Colors.white38, fontSize: 12)),
        ],
        const Spacer(),
        if (_controller.status == StageStatus.frozen)
          const Padding(
            padding: EdgeInsets.only(right: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.lock_outline, size: 13, color: Color(0xFFFFB65C)),
                SizedBox(width: 4),
                Text('已冻结', style: TextStyle(color: Color(0xFFFFB65C), fontSize: 12)),
              ],
            ),
          ),
        _IconPill(
          icon: Icons.close,
          tooltip: '退出展台（Esc）',
          onTap: widget.onClose,
        ),
      ],
    );
  }

  Widget _toolbar(BuildContext context) {
    final accent = WbTheme.activeColor(context);
    final frozen = _controller.status == StageStatus.frozen;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _IconPill(
                icon: frozen ? Icons.play_arrow : Icons.pause,
                tooltip: frozen ? '继续取景（空格）' : '冻结画面（空格）',
                onTap: _toggleFreeze,
                active: frozen,
              ),
              _IconPill(
                icon: Icons.rotate_90_degrees_cw,
                tooltip: '旋转 90°（R）',
                onTap: _controller.rotate,
                badge: _controller.quarterTurns == 0
                    ? null
                    : '${_controller.quarterTurns * 90}°',
              ),
              _IconPill(
                icon: Icons.flip,
                tooltip: '左右镜像（M）',
                onTap: _controller.toggleMirror,
                active: _controller.mirrored,
              ),
              if (_controller.source?.canSwitch ?? false)
                _IconPill(
                  icon: Icons.cameraswitch_outlined,
                  tooltip: '切换摄像头',
                  onTap: () => _controller.source?.switchCamera(),
                ),
              const SizedBox(width: 6),
              _AnnotateButton(onTap: widget.onAnnotate),
              const SizedBox(width: 6),
              _CaptureButton(
                accent: accent,
                busy: _capturing,
                onTap: _shoot,
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          frozen
              ? '空格 继续 · R 旋转 · A 边看边圈 · Enter 抓拍 · Esc 退出'
              : '空格 冻结 · R 旋转 · M 镜像 · A 边看边圈 · Enter 抓拍 · Esc 退出',
          style: const TextStyle(color: Colors.white24, fontSize: 11.5),
        ),
      ],
    );
  }

  Widget _errorCard(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Container(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                _controller.isUnsupported
                    ? Icons.videocam_off_outlined
                    : Icons.error_outline,
                size: 30,
                color: Colors.white38,
              ),
              const SizedBox(height: 12),
              Text(
                _controller.isUnsupported ? '这里打不开摄像头' : '展台没打开',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _controller.errorMessage ?? '未知原因',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white54, fontSize: 12.5, height: 1.5),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  _TextPill(label: '重试', onTap: _controller.retry),
                  const SizedBox(width: 10),
                  _TextPill(label: '返回画布', onTap: widget.onClose, filled: true),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toastChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.check, size: 14, color: Colors.white70),
          const SizedBox(width: 6),
          Text(text, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ],
      ),
    );
  }
}

/// 展台工具条上的圆形图标按钮。这里不复用 [WbIconButton]：那套颜色跟着
/// 主题走，浅色主题下会把白底按钮丢在黑背景上，而展台永远是黑的。
class _IconPill extends StatelessWidget {
  const _IconPill({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.badge,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: MiuixTooltipBox(
        positioning: MiuixTooltipAnchorPosition.below,
        tooltip: (context, scope) => MiuixPlainTooltip(scope: scope, child: Text(tooltip)),
        child: MiuixIconButton(
          onPressed: onTap,
          backgroundColor: active ? Colors.white.withValues(alpha: 0.16) : null,
          cornerRadius: 9,
          minWidth: 38,
          minHeight: 38,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              MiuixIcon(
                icon: icon,
                size: 19,
                tint: active ? Colors.white : Colors.white.withValues(alpha: 0.72),
              ),
              if (badge != null) ...<Widget>[
                const SizedBox(width: 4),
                Text(
                  badge!,
                  style: const TextStyle(color: Colors.white60, fontSize: 10.5),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AnnotateButton extends StatelessWidget {
  const _AnnotateButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MiuixButton(
      onPressed: onTap,
      minWidth: 0,
      minHeight: 0,
      cornerRadius: 999,
      insideMargin: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      colors: MiuixButtonColors(
        color: Colors.white.withValues(alpha: 0.08),
        disabledColor: Colors.white.withValues(alpha: 0.04),
        contentColor: Colors.white70,
        disabledContentColor: Colors.white38,
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.draw_outlined, size: 16, color: Colors.white70),
          SizedBox(width: 7),
          Text(
            '边看边圈',
            style: TextStyle(color: Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _CaptureButton extends StatelessWidget {
  const _CaptureButton({required this.accent, required this.busy, required this.onTap});

  final Color accent;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MiuixButton(
      onPressed: busy ? null : onTap,
      minWidth: 0,
      minHeight: 0,
      cornerRadius: 999,
      insideMargin: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      colors: MiuixButtonColors(
        color: accent,
        disabledColor: accent.withValues(alpha: 0.55),
        contentColor: Colors.white,
        disabledContentColor: Colors.white70,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (busy)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 1.8, color: Colors.white),
            )
          else
            const Icon(Icons.camera_alt, size: 16, color: Colors.white),
          const SizedBox(width: 7),
          const Text(
            '抓拍到画布',
            style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _TextPill extends StatelessWidget {
  const _TextPill({required this.label, required this.onTap, this.filled = false});

  final String label;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final accent = WbTheme.activeColor(context);
    return MiuixButton(
      onPressed: onTap,
      minWidth: 0,
      minHeight: 0,
      cornerRadius: 999,
      insideMargin: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      colors: filled
          ? MiuixButtonColors(
              color: accent,
              disabledColor: accent,
              contentColor: Colors.white,
              disabledContentColor: Colors.white70,
            )
          : MiuixButtonColors(
              color: Colors.white.withValues(alpha: 0.08),
              disabledColor: Colors.white.withValues(alpha: 0.04),
              contentColor: Colors.white70,
              disabledContentColor: Colors.white38,
            ),
      child: Text(
        label,
        style: TextStyle(
          color: filled ? Colors.white : Colors.white70,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

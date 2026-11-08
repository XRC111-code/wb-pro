import 'package:flutter/foundation.dart';

import '../model/stage_frame.dart';
import '../services/stage_source.dart';

enum StageStatus { idle, starting, live, frozen, error }

/// 视频展台的状态机。
///
/// 只做三件事：开/关摄像头、冻结一张静帧、把抓到的帧转成画布能用的字节。
/// 元素怎么插进画布、插多大，交给主页——那是画布的规则，不是展台的规则。
class StageController extends ChangeNotifier {
  StageController({StageSource Function()? sourceFactory})
      : _sourceFactory = sourceFactory ?? CameraStageSource.new;

  final StageSource Function() _sourceFactory;

  StageSource? _source;
  StageStatus _status = StageStatus.idle;
  String? _error;
  bool _unsupported = false;
  Uint8List? _frozen;
  int _quarterTurns = 0;
  bool _mirrored = false;
  int _shotCount = 0;
  bool _disposed = false;

  StageStatus get status => _status;
  String? get errorMessage => _error;
  bool get isUnsupported => _unsupported;
  Uint8List? get frozenBytes => _frozen;
  int get quarterTurns => _quarterTurns;
  bool get mirrored => _mirrored;
  int get shotCount => _shotCount;
  StageSource? get source => _source;

  bool get isBusy => _status == StageStatus.starting;

  Future<void> start() async {
    if (_status == StageStatus.starting || _status == StageStatus.live) return;
    _status = StageStatus.starting;
    _error = null;
    _unsupported = false;
    _notify();

    final source = _sourceFactory();
    _source = source;
    try {
      await source.start();
      if (_disposed) {
        await source.stop();
        return;
      }
      _status = StageStatus.live;
    } on StageException catch (error) {
      _status = StageStatus.error;
      _error = error.message;
      _unsupported = error.unsupported;
    } catch (error) {
      // 插件缺失（Linux / macOS）抛的是 MissingPluginException 之类的东西，
      // 不是我们自己的异常。文案上仍然给一句能操作的话。
      _status = StageStatus.error;
      _error = '摄像头打不开：$error';
    }
    _notify();
  }

  Future<void> retry() async {
    await _source?.stop();
    _source = null;
    _status = StageStatus.idle;
    _frozen = null;
    _quarterTurns = 0;
    _mirrored = false;
    _notify();
    await start();
  }

  /// 冻住当前画面。展台讲课时最常用的动作：手一停、画面别抖，再圈重点。
  Future<void> freeze() async {
    final source = _source;
    if (source == null || _status != StageStatus.live) return;
    try {
      final bytes = await source.capture();
      if (_disposed) return;
      _frozen = bytes;
      _status = StageStatus.frozen;
      _error = null;
    } on StageException catch (error) {
      _error = error.message;
    } catch (error) {
      _error = '冻结失败：$error';
    }
    _notify();
  }

  void resume() {
    if (_status != StageStatus.frozen) return;
    _frozen = null;
    _status = StageStatus.live;
    _notify();
  }

  void rotate() {
    _quarterTurns = (_quarterTurns + 1) % 4;
    _notify();
  }

  void toggleMirror() {
    _mirrored = !_mirrored;
    _notify();
  }

  /// 抓一帧进画布。
  ///
  /// 冻结状态下直接复用那张静帧，而不是重新跟摄像头要一张：老师看到的是冻结
  /// 的那一页，抓拍却抓到半秒后翻过去的一页，这种错位没法解释。
  Future<StageShot?> shoot() async {
    final source = _source;
    final raw = _frozen;
    if (raw == null && (source == null || _status != StageStatus.live)) {
      return null;
    }
    try {
      final bytes = raw ?? await source!.capture();
      final shot = await composeStageShot(
        bytes,
        quarterTurns: _quarterTurns,
        mirrored: _mirrored,
      );
      if (_disposed) return null;
      _shotCount++;
      _error = null;
      _notify();
      return shot;
    } catch (error) {
      _error = '抓拍失败：$error';
      _notify();
      return null;
    }
  }

  Future<void> stop() async {
    final source = _source;
    _source = null;
    _status = StageStatus.idle;
    _frozen = null;
    _quarterTurns = 0;
    _mirrored = false;
    _error = null;
    _unsupported = false;
    _shotCount = 0;
    _notify();
    await source?.stop();
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

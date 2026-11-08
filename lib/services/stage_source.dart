import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

/// 展台取景失败。带上 [unsupported]，界面就能区分「这台机器没插摄像头」和
/// 「这个系统压根没做」——前者让老师检查连接，后者只能换个办法。
class StageException implements Exception {
  const StageException(this.message, {this.unsupported = false});

  final String message;
  final bool unsupported;

  @override
  String toString() => message;
}

/// 展台的视频来源。
///
/// 抽成接口不是为了将来接别的东西，是为了让状态机和界面能在没有摄像头的机器
/// 上被测到：测试塞一个假的源就能把「冻结 → 抓拍 → 插入画布」整条链路跑完。
abstract class StageSource {
  Future<void> start();

  Future<void> stop();

  /// 实时画面。只有 live 状态会用到；冻结之后界面自己画静帧。
  Widget buildPreview(BuildContext context);

  /// 抓一帧原始像素。冻结和抓拍都走它。
  Future<Uint8List> capture();

  bool get canSwitch;

  Future<void> switchCamera();

  /// 原始画面的宽高比，用来给画面算出「铺满但不越界」的框。
  double get aspectRatio;

  /// 摄像头名字，显示在展台顶部，方便确认用的是哪一个（一体机上常插着
  /// 内置摄像头和实物展台两个）。
  String get label;
}

/// 真实摄像头。
///
/// 平台差异全压在这一个类里：
/// - Android / iOS：先要权限，再枚举设备；
/// - Windows：`camera_windows` 提供实现，权限交给系统的设备隐私开关；
/// - macOS / Linux：官方还没有实现，直接告诉用户「换台机器」。
class CameraStageSource implements StageSource {
  CameraController? _controller;
  List<CameraDescription> _cameras = const <CameraDescription>[];
  int _index = 0;

  static bool get _platformSupported {
    if (kIsWeb) return true;
    return Platform.isAndroid || Platform.isIOS || Platform.isWindows;
  }

  @override
  String get label {
    if (_cameras.isEmpty) return '摄像头';
    final name = _cameras[_index].name;
    return name.isEmpty ? '摄像头 ${_index + 1}' : name;
  }

  @override
  bool get canSwitch => _cameras.length > 1;

  @override
  double get aspectRatio {
    final value = _controller?.value;
    if (value == null || !value.isInitialized) return 4 / 3;
    final ratio = value.aspectRatio;
    return ratio.isFinite && ratio > 0 ? ratio : 4 / 3;
  }

  @override
  Future<void> start() async {
    if (!_platformSupported) {
      throw const StageException(
        '这个系统还没有摄像头实现（Windows 与 Android 可用），可以先「插入图片」代替',
        unsupported: true,
      );
    }

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      final status = await Permission.camera.request();
      if (!status.isGranted) {
        throw const StageException('没有摄像头权限，展台打不开');
      }
    }

    _cameras = await availableCameras();
    if (_cameras.isEmpty) {
      throw const StageException('没找到摄像头，检查一下展台的 USB 线和系统里的设备列表');
    }
    await _open(0);
  }

  Future<void> _open(int index) async {
    await _controller?.dispose();
    final controller = CameraController(
      _cameras[index],
      ResolutionPreset.veryHigh,
      enableAudio: false,
    );
    _controller = controller;
    try {
      await controller.initialize();
    } on CameraException catch (error) {
      _controller = null;
      await controller.dispose();
      throw StageException(_describe(error));
    }
    _index = index;
  }

  String _describe(CameraException error) {
    return switch (error.code) {
      'CameraAccessDenied' => '摄像头权限被拒绝了，去系统设置里打开',
      'CameraAccessDeniedWithoutPrompt' => '摄像头权限被拒绝，需要手动到系统设置里打开',
      'cameraNotFound' => '没找到摄像头',
      _ => '摄像头打不开：${error.description ?? error.code}',
    };
  }

  @override
  Widget buildPreview(BuildContext context) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const ColoredBox(color: Color(0xFF0B0C0E));
    }
    return CameraPreview(controller);
  }

  @override
  Future<Uint8List> capture() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      throw const StageException('摄像头还没准备好');
    }
    try {
      final file = await controller.takePicture();
      return await file.readAsBytes();
    } on CameraException catch (error) {
      throw StageException('抓拍失败：${error.description ?? error.code}');
    }
  }

  @override
  Future<void> switchCamera() async {
    if (_cameras.length < 2) return;
    await _open((_index + 1) % _cameras.length);
  }

  @override
  Future<void> stop() async {
    final controller = _controller;
    _controller = null;
    await controller?.dispose();
  }
}

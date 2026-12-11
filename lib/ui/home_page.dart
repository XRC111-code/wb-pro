import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../io/document.dart';
import '../io/document_store.dart';
import '../io/export_png.dart';
import '../io/export_svg.dart';
import '../model/canvas_style.dart';
import '../model/element.dart';
import '../model/stage_frame.dart';
import '../render/painting.dart';
import '../state/editor_controller.dart';
import '../state/stage_controller.dart';
import '../util/id.dart';
import 'actions.dart';
import 'canvas_view.dart';
import 'inspector_panel.dart';
import 'layer_panel.dart';
import 'shortcut_sheet.dart';
import 'stage_backdrop.dart';
import 'stage_view.dart';
import 'status_bar.dart';
import 'text_overlay.dart';
import 'theme.dart';
import 'tool_rail.dart';
import 'widgets.dart';

/// 主界面。
///
/// 职责边界：这里只做「把 IO、对话框、布局串起来」，所有编辑规则都在
/// [EditorController] 里。这样 90% 的行为可以脱离 Widget 测试。
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.onToggleTheme,
    this.initialCanvasColor = kCanvasPaper,
    this.stageController,
  });

  final VoidCallback onToggleTheme;

  /// 首次打开时空白文档的底色，由 [WbApp] 按当前主题给出。
  final Color initialCanvasColor;

  /// 测试用：注入一个带假摄像头的展台控制器。
  ///
  /// 真机上摄像头永远由主页自己创建和销毁；测试环境里没有摄像头插件，
  /// 不注入就没法把「边看边圈」这条链路跑通。
  final StageController? stageController;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final EditorController _controller;
  late final WbActions _actions;

  String? _editingId;
  final GlobalKey<TextEditorOverlayState> _editorKey =
      GlobalKey<TextEditorOverlayState>();
  Timer? _autosaveTimer;
  bool _inspectorOpen = true;
  bool _layersOpen = false;
  bool _stageOpen = false;
  bool _busy = false;
  late final StageController _stage;

  /// 文档创建时间。必须跨自动保存保持稳定：每次编码都取 `DateTime.now()`
  /// 会让文件的 createdAt 一路漂到「最后一次保存」。
  DateTime? _createdAt;

  /// 批注模式：展台画面垫在画布最底下，直接在上面圈。
  ///
  /// 和全屏取景分开两个状态，是因为它们的「画面属于谁」不一样：全屏时画面
  /// 是主角，画布不存在；批注时画面只是画布上的一张底图，笔迹才是主角。
  bool _stageAnnotating = false;
  /// 画面在画布世界坐标里占的矩形。批注和抓拍都用它，圈才不会漂。
  Rect? _stageFrame;
  /// 进入批注模式时已有多少元素：这之后新增的才算「这一批批注」。
  int _annotationBase = 0;
  /// 抓拍 / 退出正在进行。都是「读一帧、写一次文档」的异步动作，连点两下
  /// 会插两张图、或者在同一帧上退两次。
  bool _stageBusy = false;
  /// 展台控制器是不是自己创建的。外部注入（测试）时不能替人家 dispose。
  late final bool _ownsStage;

  WbDocument? _recovery;

  @override
  void initState() {
    super.initState();
    _controller = EditorController();
    _ownsStage = widget.stageController == null;
    _stage = widget.stageController ?? StageController();
    // 先定底色再挂监听：这一步会顺带把默认笔色翻到能看清的一面，但它不是
    // 用户的编辑，不该触发自动保存。
    _controller.setCanvasColor(widget.initialCanvasColor, markDirty: false);
    _controller.addListener(_onControllerChanged);
    _actions = _buildActions();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAutosave());
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    if (_ownsStage) _stage.dispose();
    super.dispose();
  }

  // ── 视频展台 ───────────────────────────────────────────────────────────────

  Future<void> _openStage() async {
    if (_stageOpen) return;
    // 批注模式里再点「展台」，意思就是「回到全屏取景」：先把这一页收好，
    // 再重新开摄像头。比按钮点了没反应强。
    if (_stageAnnotating) {
      await _exitAnnotation();
      if (!mounted) return;
    }
    setState(() => _stageOpen = true);
  }

  Future<void> _closeStage() async {
    if (!_stageOpen) return;
    setState(() => _stageOpen = false);
    await _stage.stop();
  }

  /// 从全屏取景切到「边看边圈」。
  ///
  /// 摄像头不关，画面从「铺满窗口」变成「画布上的一张底图」：位置写在世界
  /// 坐标里，缩放到 4× 也还是严丝合缝。空白文档放在视口中央；已经写过东西
  /// 就排到内容右边一屏——把画面盖在旧笔记上，旧笔迹会浮在课本上，看不清。
  void _annotateStage() {
    final source = _stage.source;
    if (source == null || _stageAnnotating) return;
    final viewport = _controller.viewport;
    final portrait = defaultTargetPlatform == TargetPlatform.android &&
        MediaQuery.orientationOf(context) == Orientation.portrait;
    final aspect = stagePreviewAspect(
      cameraAspect: source.aspectRatio,
      portrait: portrait,
      quarterTurns: _stage.quarterTurns,
    );
    final frame = stageBackdropRect(
      area: stageTargetArea(
        visible: viewport.visibleWorld,
        content: _controller.contentBounds,
      ),
      aspectRatio: aspect,
    );

    setState(() {
      _stageOpen = false;
      _stageAnnotating = true;
      _stageFrame = frame;
      _annotationBase = _controller.elements.length;
    });
    _controller.clearSelection();
    // 进来就是为了画，不用再切一次工具，落笔即是笔迹。
    _controller.setTool(ToolKind.pen);
    // 深色画布上的默认笔是白的，白笔圈在白课本上等于没画。按纸面重新瞄
    // 一下颜色：本来就看得见的笔保持不动，只在看不见时换成黑。
    _controller.setStyle(
      _controller.style.copyWith(
        stroke: readableInk(_controller.style.stroke, kCanvasPaper),
      ),
    );
    viewport.centerOn(frame.center);
  }

  /// 退出批注模式。
  ///
  /// [keepFrame] 为 true 且这一批里画过东西时，自动把当前画面抓进画布：圈
  /// 是画在画面上的，画面一撤，圈就悬在空白处，谁也看不出当初圈的是什么。
  Future<void> _exitAnnotation({bool keepFrame = true}) async {
    if (!_stageAnnotating || _stageBusy) return;
    _stageBusy = true;
    try {
      final frame = _stageFrame;
      final drew = _controller.elements.length > _annotationBase;
      if (keepFrame && drew && frame != null) {
        final shot = await _stage.shoot();
        // 自动补的那张不抢选中：老师退出后想继续改的是刚才画的圈，不是图。
        if (shot != null) {
          _insertStageShot(shot, frame, at: _annotationBase, select: false);
        }
      }
      if (!mounted) return;
      setState(() {
        _stageAnnotating = false;
        _stageFrame = null;
      });
      await _stage.stop();
      _notice('展台已关闭');
    } finally {
      _stageBusy = false;
    }
  }

  /// 拍下这一页：画面固化进画布，然后退出。
  Future<void> _shootStagePage() async {
    final frame = _stageFrame;
    if (!_stageAnnotating || frame == null || _stageBusy) return;
    _stageBusy = true;
    try {
      final shot = await _stage.shoot();
      if (shot == null || !mounted) return;
      _insertStageShot(shot, frame, at: _annotationBase, select: false);
    } finally {
      _stageBusy = false;
    }
    // 图已经存好了，退出时不必再补一张。
    await _exitAnnotation(keepFrame: false);
    if (mounted) _notice('这一页已存进画布');
  }

  void _toggleStageFreeze() {
    if (_stage.status == StageStatus.frozen) {
      _stage.resume();
    } else {
      _stage.freeze();
    }
  }

  /// 把一帧插到画布上给定位置。
  ///
  /// [at] 是插入层级：图要垫在这一批批注下面，否则会把刚画的圈盖住。
  void _insertStageShot(StageShot shot, Rect frame, {int? at, bool select = true}) {
    final element = ImageElement(
      id: newId('el'),
      frame: frame,
      bytes: shot.bytes,
      mimeType: 'image/png',
      label: '展台 ${DateTime.now().toString().substring(0, 16)}',
    );
    _controller.addElement(element, select: select, at: at);
    ImageRegistry.ensure(element, () {});
  }

  /// 抓拍进画布：插在视口中央，长边不超过 640 世界单位。
  ///
  /// 640 是「一屏能看全一页 A4」和「文字还认得出」之间的折中：再小就得靠
  /// 缩放看字，再大一次展台抓拍就顶满整块画布。抓完自动选中，方便立刻拖动。
  Future<void> _captureStage(StageShot shot) async {
    const maxSide = 640.0;
    final scale = math.min(1.0, maxSide / math.max(shot.size.width, shot.size.height));
    final size = Size(shot.size.width * scale, shot.size.height * scale);
    final viewport = _controller.viewport;
    final center = viewport.size.isEmpty
        ? Offset.zero
        : viewport.toWorld(Offset(viewport.size.width / 2, viewport.size.height / 2));

    final element = ImageElement(
      id: newId('el'),
      frame: Rect.fromCenter(center: center, width: size.width, height: size.height),
      bytes: shot.bytes,
      mimeType: 'image/png',
      label: '展台 ${DateTime.now().toString().substring(0, 16)}',
    );
    _controller.addElement(element);
    _controller.selectOnly(element.id);
    ImageRegistry.ensure(element, () {});
    // 展台自己会显示「已插入画布」，这里再来一条就会压在它的工具条上。
    if (!_stageOpen) _notice('已抓拍到画布');
  }

  // ── 自动保存 ───────────────────────────────────────────────────────────────

  void _onControllerChanged() {
    if (!_controller.dirty) return;
    _autosaveTimer?.cancel();
    // 2 秒静默期：连续落笔时不写盘，停手之后才落一次。
    _autosaveTimer = Timer(const Duration(seconds: 2), _writeAutosave);
  }

  Future<void> _writeAutosave() async {
    if (!_controller.dirty) return;
    final document = _buildDocument();
    String json;
    try {
      // 编码是纯 CPU 活：JSON 拼装 + 图片 base64。文档一大（几张展台抓拍），
      // 在主线程做会直接卡住一帧，而自动保存是每 2 秒可能触发一次的。
      // 丢到后台 isolate，前端照常响应。
      json = await Isolate.run(() => document.encode());
    } catch (_) {
      // 平台不支持后台 isolate 时退回主线程：慢一点，但绝不能丢存档。
      json = document.encode();
    }
    await AutosaveStore.write(json);
  }

  Future<void> _checkAutosave() async {
    final raw = await AutosaveStore.read();
    if (raw == null || !mounted) return;
    try {
      final result = WbDocument.decode(raw);
      if (result.document.elements.isEmpty) return;
      if (!mounted) return;
      setState(() {
        _recovery = result.document;
      });
    } on DocumentException {
      // 存档坏了就当没有，不要用一个错误弹窗迎接用户。
    }
  }

  // ── 文档 ───────────────────────────────────────────────────────────────────

  WbDocument _buildDocument() => WbDocument(
        name: _controller.name,
        elements: _controller.elements,
        canvasColor: _controller.canvasColor,
        pan: _controller.viewport.pan,
        zoom: _controller.viewport.zoom,
        createdAt: _createdAt,
      );

  void _loadDocument(WbDocument document, {String? path}) {
    _cancelEditing();
    ImageRegistry.clear();
    _createdAt = document.createdAt ?? DateTime.now();
    _controller.loadDocument(
      name: document.name,
      elements: document.elements,
      filePath: path,
      pan: document.pan,
      zoom: document.zoom,
      canvasColor: document.canvasColor,
    );
  }

  /// 新文档的底色跟随当前主题：深色界面下新建一张深绿纸，才不会一打开就是
  /// 一块刺眼的白，也不会和底栏外壳割裂成两种颜色。之后它归文档所有，
  /// 切主题不会再变。
  Color get _freshCanvasColor => Theme.of(context).brightness == Brightness.dark
      ? kCanvasGreen
      : kCanvasPaper;

  Future<void> _newDocument() async {
    if (!await _confirmDiscard()) return;
    _loadDocument(WbDocument(
      name: '未命名白板',
      elements: const <WbElement>[],
      canvasColor: _freshCanvasColor,
    ));
    await AutosaveStore.clear();
  }

  Future<void> _openDocument() async {
    if (!await _confirmDiscard()) return;
    final file = await DocumentStore.openDocument();
    if (file == null) return;
    await _openContent(file.content, name: file.name, path: file.path);
  }

  Future<void> _openContent(String content,
      {required String name, String? path}) async {
    try {
      final result = WbDocument.decode(content);
      _loadDocument(result.document, path: path);
      if (result.hasWarnings) _notice(result.warnings.join(' '));
    } on DocumentException catch (error) {
      _notice('打开失败：${error.message}');
    }
  }

  Future<void> _save() async {
    final path = _controller.filePath;
    if (path == null) {
      await _saveAs();
      return;
    }
    await _writeDocument(path);
  }

  Future<void> _saveAs() async {
    final path = await DocumentStore.chooseSavePath(_controller.name);
    if (path == null) return;
    await _writeDocument(path);
  }

  Future<void> _writeDocument(String path) async {
    final content = _buildDocument().encode();
    var saved = path;
    if (!await DocumentStore.writeText(path, content)) {
      // Android 的 SAF 路径无法直接写；降级到应用目录，至少不丢内容。
      final fallback = await DocumentStore.writeToDocuments(
        '${_controller.name}.wbpro',
        Uint8List.fromList(utf8.encode(content)),
      );
      if (fallback == null) {
        _notice('保存失败：没有写入权限');
        return;
      }
      saved = fallback;
    }
    _controller.markSaved(saved);
    await AutosaveStore.clear();
    _notice('已保存到 $saved');
  }

  Future<void> _renameDocument() async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _RenameDialog(initial: _controller.name),
    );
    if (name != null) {
      _controller.rename(name);
      _controller.setDirty(true);
    }
  }

  Future<void> _clearCanvas() async {
    if (_controller.elements.isEmpty) return;
    final ok = await _confirm(
      '清空画布',
      '将删除全部 ${_controller.elements.length} 个元素。可以用 Ctrl+Z 撤销。',
      confirmLabel: '清空',
      danger: true,
    );
    if (ok) _controller.clearCanvas();
  }

  /// 换画布底色。
  ///
  /// 只改底色和「下一次新建」的笔色，不动已有元素。切换后如果默认笔色被
  /// 翻转了，明确说一句 —— 用户看到工具栏颜色变了却不知道为什么，比看不见
  /// 线条更让人困惑。
  Future<void> _chooseCanvasColor() async {
    final preset = await showDialog<CanvasPreset>(
      context: context,
      builder: (context) => _CanvasColorDialog(current: _controller.canvasColor),
    );
    if (preset == null) return;
    final before = _controller.style.stroke;
    _controller.setCanvasColor(preset.color);
    final inkChanged = _controller.style.stroke.toARGB32() != before.toARGB32();
    if (_controller.elements.isNotEmpty && inkChanged) {
      _notice('画布已换成「${preset.name}」。已画的内容不会自动换色，'
          '选中后可在属性面板里调；新画的笔已改为${isDarkCanvas(preset.color) ? '浅色' : '深色'}。');
    } else if (inkChanged) {
      _notice('画布已换成「${preset.name}」，默认画笔改为${isDarkCanvas(preset.color) ? '浅色' : '深色'}。');
    }
  }

  Future<bool> _confirmDiscard() async {
    if (!_controller.dirty) return true;
    return _confirm(
      '放弃未保存的修改？',
      '当前白板有尚未保存的修改。继续操作会丢弃它们（自动存档仍会保留最近一份）。',
      confirmLabel: '放弃修改',
      danger: true,
    );
  }

  Future<bool> _confirm(
    String title,
    String message, {
    String confirmLabel = '确定',
    bool danger = false,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: 360, child: Text(message)),
        actions: <Widget>[
          MiuixTextButton(
            '取消',
            onPressed: () => Navigator.of(context).pop(false),
            minWidth: 0,
            minHeight: 0,
            cornerRadius: 10,
            insideMargin:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            textStyle: const TextStyle(fontSize: 14),
          ),
          MiuixButton(
            onPressed: () => Navigator.of(context).pop(true),
            minWidth: 0,
            minHeight: 0,
            cornerRadius: 10,
            insideMargin:
                const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
            colors: danger
                ? const MiuixButtonColors(
                    color: Color(0xFFE94634),
                    disabledColor: Color(0xFFF3C9C4),
                    contentColor: Colors.white,
                    disabledContentColor: Colors.white,
                  )
                : MiuixButtonDefaults.buttonColorsPrimary(context),
            child: Text(confirmLabel, style: const TextStyle(fontSize: 14)),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  // ── 导出 / 导入 ────────────────────────────────────────────────────────────

  Future<void> _exportPng() async {
    if (_controller.elements.isEmpty) {
      _notice('画布上还没有内容');
      return;
    }
    final path = await DocumentStore.chooseSavePath(
      _controller.name,
      extension: 'png',
      label: 'PNG 图片',
    );
    if (path == null) return;

    setState(() => _busy = true);
    try {
      // 导出就是「把这块画布拍下来」：底色跟着文档走，否则深色画布导出来是
      // 一张白底图，和在屏幕上看到的不是同一件东西。
      final bytes = await exportPng(
        _controller.elements,
        options: PngExportOptions(background: _controller.canvasColor),
      );
      await _writeBytesWithFallback(
          path, bytes, '${_controller.name}.png', 'PNG');
    } catch (error) {
      _notice('导出 PNG 失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportSvg() async {
    if (_controller.elements.isEmpty) {
      _notice('画布上还没有内容');
      return;
    }
    final path = await DocumentStore.chooseSavePath(
      _controller.name,
      extension: 'svg',
      label: 'SVG 矢量图',
    );
    if (path == null) return;

    setState(() => _busy = true);
    try {
      final svg = exportSvg(
        _controller.elements,
        options: SvgExportOptions(background: _controller.canvasColor),
      );
      await _writeBytesWithFallback(
        path,
        Uint8List.fromList(utf8.encode(svg)),
        '${_controller.name}.svg',
        'SVG',
      );
    } catch (error) {
      _notice('导出 SVG 失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _writeBytesWithFallback(
    String path,
    Uint8List bytes,
    String name,
    String label,
  ) async {
    if (await DocumentStore.writeBytes(path, bytes)) {
      _notice('$label 已导出到 $path');
      return;
    }
    final fallback = await DocumentStore.writeToDocuments(name, bytes);
    if (fallback == null) {
      _notice('$label 导出失败：没有写入权限');
      return;
    }
    _notice('$label 已保存到 $fallback');
  }

  Future<void> _importImage() async {
    final picked = await DocumentStore.pickImage();
    if (picked == null) return;

    int width;
    int height;
    try {
      final codec = await ui.instantiateImageCodec(picked.bytes);
      final frame = await codec.getNextFrame();
      width = frame.image.width;
      height = frame.image.height;
      frame.image.dispose();
      codec.dispose();
    } catch (_) {
      _notice('这张图片无法解码：${picked.name}');
      return;
    }
    if (width <= 0 || height <= 0) return;

    const maxSide = 480.0;
    final scale = math.min(1.0, maxSide / math.max(width, height));
    final size = Size(width * scale, height * scale);
    final viewport = _controller.viewport;
    final center = viewport.size.isEmpty
        ? Offset.zero
        : viewport
            .toWorld(Offset(viewport.size.width / 2, viewport.size.height / 2));

    final element = ImageElement(
      id: newId('el'),
      frame: Rect.fromCenter(
          center: center, width: size.width, height: size.height),
      bytes: picked.bytes,
      mimeType: picked.mimeType,
      label: picked.name,
    );
    _controller.addElement(element);
    ImageRegistry.ensure(element, () {});
  }

  // ── 文本编辑 ───────────────────────────────────────────────────────────────

  void _beginEditing(WbElement element) {
    setState(() => _editingId = element.id);
  }

  void _cancelEditing() {
    if (_editingId == null) return;
    setState(() => _editingId = null);
  }

  void _submitEditing(String text) {
    final id = _editingId;
    if (id == null) return;
    setState(() => _editingId = null);
    _controller.setTextContent(id, text);
  }

  // ── 其它动作 ───────────────────────────────────────────────────────────────

  Future<void> _copySelection() async {
    if (_controller.selection.isEmpty) {
      _notice('还没有选中任何元素');
      return;
    }
    await _controller.copySelection();
    _notice('已复制 ${_controller.selection.length} 个元素');
  }

  Future<void> _cutSelection() async {
    if (_controller.selection.isEmpty) return;
    await _controller.cutSelection();
    _notice('已剪切');
  }

  Future<void> _paste() async {
    final count = await _controller.paste();
    if (count == 0) _notice('剪贴板里没有可粘贴的白板内容');
  }

  Future<void> _duplicateSelection() async {
    if (_controller.selection.isEmpty) return;
    await _controller.duplicateSelection();
  }

  void _nudge(Offset delta) {
    if (_controller.selection.isEmpty) return;
    _controller.nudgeSelection(delta);
  }

  void _zoomIn() {
    final viewport = _controller.viewport;
    if (viewport.size.isEmpty) return;
    viewport.zoomAt(
      Offset(viewport.size.width / 2, viewport.size.height / 2),
      1.25,
    );
  }

  void _zoomOut() {
    final viewport = _controller.viewport;
    if (viewport.size.isEmpty) return;
    viewport.zoomAt(
      Offset(viewport.size.width / 2, viewport.size.height / 2),
      1 / 1.25,
    );
  }

  void _zoomReset() {
    final viewport = _controller.viewport;
    if (viewport.size.isEmpty) return;
    viewport.resetZoom(
      focus: Offset(viewport.size.width / 2, viewport.size.height / 2),
    );
  }

  void _zoomToFit() {
    final bounds = _controller.contentBounds;
    if (bounds == null) {
      _notice('画布上还没有内容');
      return;
    }
    _controller.viewport.fit(bounds);
  }

  void _notice(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        // 不用 SnackBar.width：它和 margin 互斥，而底部这条横条必须抬到
        // 工具条上方 —— 否则提示一出现就把十三个工具按钮全盖住。
        content: Align(
          alignment: Alignment.center,
          child: SizedBox(
            width: 460,
            child: Text(message, style: const TextStyle(fontSize: 13)),
          ),
        ),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 72),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  WbActions _buildActions() => WbActions(
        newDocument: _newDocument,
        openDocument: _openDocument,
        save: _save,
        saveAs: _saveAs,
        exportPng: _exportPng,
        exportSvg: _exportSvg,
        importImage: _importImage,
        openStage: _openStage,
        renameDocument: _renameDocument,
        showShortcuts: () => showShortcutsDialog(context),
        showAbout: () => showAboutWbPro(context),
        toggleTheme: widget.onToggleTheme,
        toggleInspector: () => setState(() => _inspectorOpen = !_inspectorOpen),
        toggleLayers: () => setState(() => _layersOpen = !_layersOpen),
        clearCanvas: _clearCanvas,
        copySelection: _copySelection,
        cutSelection: _cutSelection,
        paste: _paste,
        duplicateSelection: _duplicateSelection,
        deleteSelection: _controller.deleteSelection,
        selectAll: _controller.selectAll,
        undo: _controller.undo,
        redo: _controller.redo,
        zoomIn: _zoomIn,
        zoomOut: _zoomOut,
        zoomReset: _zoomReset,
        zoomToFit: _zoomToFit,
        toggleGrid: () => _controller.setShowGrid(!_controller.showGrid),
        toggleSnap: () => _controller.setSnapToGrid(!_controller.snapToGrid),
        toggleGuides: () => _controller.setSmartGuides(!_controller.smartGuides),
        chooseCanvasColor: _chooseCanvasColor,
      );

  // ── 快捷键 ─────────────────────────────────────────────────────────────────

  Map<ShortcutActivator, VoidCallback> _bindings() {
    final map = <ShortcutActivator, VoidCallback>{};

    void bind(
      LogicalKeyboardKey key,
      VoidCallback action, {
      bool ctrl = false,
      bool shift = false,
      bool alt = false,
    }) {
      if (ctrl) {
        map[SingleActivator(key, control: true, shift: shift, alt: alt)] =
            action;
        // macOS 上习惯用 Command；两套都注册，用户不用记平台差异。
        map[SingleActivator(key, meta: true, shift: shift, alt: alt)] = action;
      } else {
        map[SingleActivator(key, shift: shift, alt: alt)] = action;
      }
    }

    // 工具
    bind(LogicalKeyboardKey.keyV, () => _controller.setTool(ToolKind.select));
    bind(LogicalKeyboardKey.keyH, () => _controller.setTool(ToolKind.hand));
    bind(LogicalKeyboardKey.keyP, () => _controller.setTool(ToolKind.pen));
    bind(LogicalKeyboardKey.keyM,
        () => _controller.setTool(ToolKind.highlighter));
    bind(LogicalKeyboardKey.keyE, () => _controller.setTool(ToolKind.eraser));
    bind(LogicalKeyboardKey.keyK, () => _controller.setTool(ToolKind.laser));
    bind(
        LogicalKeyboardKey.keyR, () => _controller.setTool(ToolKind.rectangle));
    bind(LogicalKeyboardKey.keyO, () => _controller.setTool(ToolKind.ellipse));
    bind(LogicalKeyboardKey.keyD, () => _controller.setTool(ToolKind.diamond));
    bind(LogicalKeyboardKey.keyA, () => _controller.setTool(ToolKind.arrow));
    bind(LogicalKeyboardKey.keyL, () => _controller.setTool(ToolKind.line));
    bind(LogicalKeyboardKey.keyT, () => _controller.setTool(ToolKind.text));
    bind(LogicalKeyboardKey.keyN, () => _controller.setTool(ToolKind.note));

    // 文件
    bind(LogicalKeyboardKey.keyN, _newDocument, ctrl: true);
    bind(LogicalKeyboardKey.keyO, _openDocument, ctrl: true);
    bind(LogicalKeyboardKey.keyS, _save, ctrl: true);
    bind(LogicalKeyboardKey.keyS, _saveAs, ctrl: true, shift: true);
    bind(LogicalKeyboardKey.keyE, _exportPng, ctrl: true);

    // 编辑
    bind(LogicalKeyboardKey.keyZ, _controller.undo, ctrl: true);
    bind(LogicalKeyboardKey.keyZ, _controller.redo, ctrl: true, shift: true);
    bind(LogicalKeyboardKey.keyY, _controller.redo, ctrl: true);
    bind(LogicalKeyboardKey.keyC, _copySelection, ctrl: true);
    bind(LogicalKeyboardKey.keyX, _cutSelection, ctrl: true);
    bind(LogicalKeyboardKey.keyV, _paste, ctrl: true);
    bind(LogicalKeyboardKey.keyD, _duplicateSelection, ctrl: true);
    bind(LogicalKeyboardKey.keyA, _controller.selectAll, ctrl: true);
    bind(LogicalKeyboardKey.delete, _controller.deleteSelection);
    bind(LogicalKeyboardKey.backspace, _controller.deleteSelection);

    bind(LogicalKeyboardKey.bracketRight, _controller.bringForward, ctrl: true);
    bind(LogicalKeyboardKey.bracketLeft, _controller.sendBackward, ctrl: true);
    bind(LogicalKeyboardKey.bracketRight, _controller.bringToFront,
        ctrl: true, shift: true);
    bind(LogicalKeyboardKey.bracketLeft, _controller.sendToBack,
        ctrl: true, shift: true);

    // 方向键微移
    const step = 1.0;
    const fast = 10.0;
    bind(LogicalKeyboardKey.arrowLeft, () => _nudge(const Offset(-step, 0)));
    bind(LogicalKeyboardKey.arrowRight, () => _nudge(const Offset(step, 0)));
    bind(LogicalKeyboardKey.arrowUp, () => _nudge(const Offset(0, -step)));
    bind(LogicalKeyboardKey.arrowDown, () => _nudge(const Offset(0, step)));
    bind(LogicalKeyboardKey.arrowLeft, () => _nudge(const Offset(-fast, 0)),
        shift: true);
    bind(LogicalKeyboardKey.arrowRight, () => _nudge(const Offset(fast, 0)),
        shift: true);
    bind(LogicalKeyboardKey.arrowUp, () => _nudge(const Offset(0, -fast)),
        shift: true);
    bind(LogicalKeyboardKey.arrowDown, () => _nudge(const Offset(0, fast)),
        shift: true);

    // 视图
    bind(LogicalKeyboardKey.equal, _zoomIn, ctrl: true);
    bind(LogicalKeyboardKey.equal, _zoomIn, ctrl: true, shift: true);
    bind(LogicalKeyboardKey.minus, _zoomOut, ctrl: true);
    bind(LogicalKeyboardKey.digit0, _zoomReset, ctrl: true);
    bind(LogicalKeyboardKey.digit1, _zoomToFit, shift: true);
    bind(LogicalKeyboardKey.keyG,
        () => _controller.setShowGrid(!_controller.showGrid),
        ctrl: true);
    bind(
      LogicalKeyboardKey.keyG,
      () => _controller.setSnapToGrid(!_controller.snapToGrid),
      ctrl: true,
      shift: true,
    );

    // 视图
    bind(LogicalKeyboardKey.keyV, _openStage, ctrl: true, shift: true);
    bind(LogicalKeyboardKey.keyL, () => setState(() => _layersOpen = !_layersOpen),
        ctrl: true, shift: true);
    bind(
        LogicalKeyboardKey.keyP,
        () => setState(() => _inspectorOpen = !_inspectorOpen),
        ctrl: true,
        alt: true);

    // 帮助
    bind(LogicalKeyboardKey.slash, () => showShortcutsDialog(context),
        shift: true);

    // 展台批注
    //
    // 不另开一套快捷键作用域：批注时画布的工具键（P/V/R…）还得能用，两套
    // 作用域叠在一起反而会互相吃掉。这里只按状态补三个键。
    if (_stageAnnotating) {
      bind(LogicalKeyboardKey.enter, _shootStagePage);
      bind(LogicalKeyboardKey.keyF, _toggleStageFreeze);
    }

    bind(LogicalKeyboardKey.escape, () {
      if (_stageAnnotating) {
        _exitAnnotation();
        return;
      }
      _controller.setTool(ToolKind.select);
      _controller.clearSelection();
    });

    return map;
  }

  // ── 布局 ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < WbTheme.compactBreakpoint;

    // 底部一条线上要并排放三块：左下统计、中间工具条、右下缩放。
    // 窗口不够宽时不硬挤，把两侧的状态收起来，只留工具条。
    final roomForFooter = width >= 940;

    return Scaffold(
      body: CallbackShortcuts(
        bindings: _editingId == null
            // 展台全屏盖住画布时不接画布快捷键，否则在展台里按 R 会顺手把
            // 画布工具切成矩形。
            ? (_stageOpen ? const <ShortcutActivator, VoidCallback>{} : _bindings())
            : const <ShortcutActivator, VoidCallback>{},
        child: Focus(
          autofocus: true,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              // 属性面板跟着选中走：选中什么就显示什么，取消选中自动收起。
              final showInspector = !compact &&
                  _inspectorOpen &&
                  _controller.selection.isNotEmpty;
              return Stack(
                children: <Widget>[
                  // 画布止于底栏上沿，而不是铺满整窗再被底栏盖住。
                  //
                  // 底栏现在是 70px 的实色外壳（快捷白板的结构）。若画布仍
                  // `Positioned.fill`，那一带会被永久遮住：用户在底部落笔，
                  // 笔迹直接落在外壳底下看不见，但内容其实画上了——这是最
                  // 难受的一类「看不见的操作生效」。
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    bottom: WbTheme.shellBarHeight,
                    child: CanvasView(
                      controller: _controller,
                      onEditText: _beginEditing,
                      onNotice: _notice,
                      ignorePointers: _editingId != null,
                      onOutsidePointer: () => _editorKey.currentState?.submit(),
                      // 批注展台时把实时画面垫在元素下面。画面和笔迹在同一个
                      // 世界坐标里，缩放平移都不会让圈从字上滑开。
                      backdrop: _stageAnnotating && _stageFrame != null
                          ? StageBackdrop(
                              controller: _stage,
                              viewport: _controller.viewport,
                              frame: _stageFrame!,
                            )
                          : null,
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      // 批注展台时画面上已经有内容了，空白画布的引导语会盖住
                      // 课本上的字。
                      child: _controller.elements.isEmpty && !_stageAnnotating
                          ? _emptyHint(context)
                          : const SizedBox.shrink(),
                    ),
                  ),
                  // 顶部不留任何浮层。
                  //
                  // 之前这里是「左上文档名 + 右上动作组 + 中间自动保存提示」
                  // 三块小浮层，参考图（快捷白板）的顶部是完全干净的：只有
                  // 右上角一个时间胶囊。所有入口已下沉到底栏的「菜单」卡片
                  // 与三组工具里，文档名也搬到了菜单顶部（可点重命名）。
                  // 恢复提示条同样去掉：它只在有可恢复内容时出现，属于偶发
                  // 的干扰；自动保存本身照常进行，用户可从菜单「打开…」找回。

                  // 批注展台时的浮条：顶部居中，避开左侧图层面板与右侧属性面板。
                  if (_stageAnnotating)
                    Positioned(
                      top: WbTheme.inset,
                      left: 0,
                      right: 0,
                      child: Center(
                        // 只让这条浮条跟着展台状态重建。整页监听会在
                        // StageView.initState 的同步 notify 里撞上
                        // 「build 期间 setState」，而冻结/继续根本不需要
                        // 重建画布。
                        child: AnimatedBuilder(
                          animation: _stage,
                          builder: (context, _) => _stageAnnotateBar(context),
                        ),
                      ),
                    ),

                  // 图层面板：浮在左侧，和右侧的属性面板对称
                  if (!compact && _layersOpen)
                    Positioned(
                      top: 72,
                      left: WbTheme.inset,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight:
                              MediaQuery.sizeOf(context).height -
                              72 -
                              WbTheme.shellBarHeight -
                              WbTheme.inset,
                        ),
                        child: LayerPanel(
                          controller: _controller,
                          onClose: () => setState(() => _layersOpen = false),
                        ),
                      ),
                    ),

                  // 属性面板：浮在右侧，不推挤画布
                  if (showInspector)
                    Positioned(
                      top: 72,
                      right: WbTheme.inset,
                      // 高度跟着内容走，只在超出可视区时才截断并滚动。写死
                      // bottom 会让分区少的元素（比如一张图片）也撑成满屏。
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight:
                              MediaQuery.sizeOf(context).height -
                              72 -
                              WbTheme.shellBarHeight -
                              WbTheme.inset,
                        ),
                        child: InspectorPanel(
                          controller: _controller,
                          onClose: () => setState(() => _inspectorOpen = false),
                        ),
                      ),
                    ),

                  // 右下角的状态条：抬到工具条**上方**。
                  // 工具条现在是贴底的整宽外壳（70px），statusBar 若还停在
                  // inset 处会被它完全盖住——看不见比不显示更糟。
                  if (roomForFooter)
                    Positioned(
                      left: WbTheme.inset,
                      right: WbTheme.inset,
                      bottom: WbTheme.shellBarHeight + WbTheme.inset,
                      child: StatusBar(
                        controller: _controller,
                        actions: _actions,
                        compact: compact,
                      ),
                    ),
                  // 工具条：整宽深色外壳贴底（快捷白板的结构）。
                  //
                  // ⚠️ 底色由这里的 ColoredBox 铺，ToolRail 内部不再画背景：
                  // 之前把 color 放在 ToolRail 的 Container 上，实测只覆盖了
                  // Row 里 Expanded 那一段（左右两组卡片下面露出黑底），
                  // 形成「中间一条绿、两头黑」的断裂。SizedBox 给死高度、
                  // ColoredBox 铺满整宽，是最不容易被布局约束影响组合影响的写法。
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: SizedBox(
                      height: WbTheme.shellBarHeight,
                      child: ColoredBox(
                        color: WbTheme.shell,
                        child: ToolRail(
                          controller: _controller,
                          onImportImage: _importImage,
                          onOpenStage: _openStage,
                          inspectorOpen: showInspector,
                          onOpenInspector: () {
                            if (compact) {
                              _openInspectorSheet();
                            } else {
                              setState(() => _inspectorOpen = !_inspectorOpen);
                            }
                          },
                          // 撤销卡片**始终**渲染，不可用时只变灰
                          // （enabled: false）。若在 canUndo 为 false 时传 null，
                          // 卡片会整个消失，底栏宽度和「清屏」「更多」的位置
                          // 就跟着跳 —— 用户对按钮位置有肌肉记忆，工具条不该
                          // 随状态改变形状。
                          onUndo: _actions.undo,
                          onClear: _actions.clearCanvas,
                          onMenu: _openMainMenu,
                          onSave: _actions.save,
                          onMore: _openMoreSheet,
                        ),
                      ),
                    ),
                  ),

                  if (_editingId != null)
                    TextEditorOverlay(
                      key: _editorKey,
                      controller: _controller,
                      elementId: _editingId!,
                      onSubmit: _submitEditing,
                      onCancel: _cancelEditing,
                    ),
                  // 展台盖在所有东西之上、忙碌遮罩之下：抓拍时要能看到转圈。
                  if (_stageOpen)
                    Positioned.fill(
                      child: StageView(
                        controller: _stage,
                        onClose: _closeStage,
                        onCapture: _captureStage,
                        onAnnotate: _annotateStage,
                      ),
                    ),
                  if (_busy)
                    Positioned.fill(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: 0.18),
                        child: const Center(child: CircularProgressIndicator()),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// 批注模式下的浮条：说清现在是「画面当底图」，并给出三个动作。
  ///
  /// 浮在顶部居中而不是塞进底栏：底栏是文档工具的地盘（笔、形状、撤销），
  /// 展台是临时插进来的一个上下文，混在一起会让人分不清撤的是画还是画面。
  Widget _stageAnnotateBar(BuildContext context) {
    final frozen = _stage.status == StageStatus.frozen;
    final ink = WbTheme.onChrome(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
      decoration: WbTheme.chromeDecoration(context, radius: 999),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 7,
            height: 7,
            decoration: const BoxDecoration(
              color: Color(0xFFFF4D4F),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            frozen ? '展台批注 · 已冻结' : '展台批注中',
            style: TextStyle(
              color: ink.withValues(alpha: 0.86),
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 6),
          WbIconButton(
            icon: frozen ? Icons.play_arrow_rounded : Icons.pause_rounded,
            tooltip: frozen ? '继续取景（F）' : '冻结画面（F）',
            onPressed: _toggleStageFreeze,
            active: frozen,
          ),
          const SizedBox(width: 2),
          MiuixButton(
            onPressed: _shootStagePage,
            minWidth: 0,
            minHeight: 0,
            cornerRadius: 999,
            insideMargin: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
            colors: MiuixButtonColors(
              color: WbTheme.activeColor(context),
              disabledColor: WbTheme.activeColor(context).withValues(alpha: 0.55),
              contentColor: Colors.white,
              disabledContentColor: Colors.white70,
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.camera_alt_outlined, size: 15, color: Colors.white),
                SizedBox(width: 6),
                Text(
                  '拍下这一页',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 2),
          WbIconButton(
            icon: Icons.close_rounded,
            tooltip: '关闭展台（Esc）',
            onPressed: () => _exitAnnotation(),
          ),
        ],
      ),
    );
  }

  Widget _emptyHint(BuildContext context) {
    // 提示色从画布底色算出来，不能取 chrome 的「次要文字」——那套颜色跟着
    // 主题走，深色主题下是浅灰，摆在纸白画布上看不见；墨色画布上又反过来。
    final ink = inkOnCanvas(_controller.canvasColor);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.gesture, size: 40, color: ink.withValues(alpha: 0.16)),
          const SizedBox(height: 12),
          Text(
            '空白画布',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              color: ink.withValues(alpha: 0.48),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '按 P 开始手绘，或从下方选一个形状工具',
            style: TextStyle(fontSize: 12, color: ink.withValues(alpha: 0.34)),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _hintChip('空格 + 拖动', '平移'),
              const SizedBox(width: 8),
              _hintChip('Ctrl + 滚轮', '缩放'),
              const SizedBox(width: 8),
              _hintChip('?', '快捷键'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _hintChip(String keys, String label) {
    final ink = inkOnCanvas(_controller.canvasColor);
    final darkCanvas = isDarkCanvas(_controller.canvasColor);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: darkCanvas
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.white.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: ink.withValues(alpha: 0.10)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            keys,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: ink.withValues(alpha: 0.55),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(fontSize: 11, color: ink.withValues(alpha: 0.36)),
          ),
        ],
      ),
    );
  }

  /// 打开自动存档（如果检测到）。顶栏删掉后，这个入口搬进「菜单」。
  Future<void> _restoreAutosave() async {
    final document = _recovery;
    if (document == null) {
      _notice('没有可恢复的自动存档');
      return;
    }
    if (!await _confirmDiscard()) return;
    _loadDocument(document);
    // 恢复出来的内容还没落到用户文件上，标脏让「保存」有意义。
    _controller.setDirty(true);
    setState(() => _recovery = null);
    _notice('已恢复自动存档');
  }

  void _openInspectorSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * 0.62,
        child: InspectorPanel(
          controller: _controller,
          embedded: true,
          onClose: () => Navigator.of(sheetContext).pop(),
        ),
      ),
    );
  }

  /// 底栏「菜单」：文件、导出、视图、帮助的完整入口。
  ///
  /// 走底部弹层而不是顶栏下拉：菜单按钮现在在屏幕最下方，往上弹贴合手指/
  /// 鼠标的来向；顶栏下拉从底部按钮弹出来会横跨整个窗口。
  void _openMainMenu() {
    // compact 在 build() 里是局部变量，方法体里拿不到，这里现算一次。
    final narrow = MediaQuery.sizeOf(context).width < WbTheme.compactBreakpoint;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => _MainMenuSheet(
        controller: _controller,
        actions: _actions,
        onToggleInspector: () {
          Navigator.of(sheetContext).pop();
          if (narrow) {
            _openInspectorSheet();
          } else {
            setState(() => _inspectorOpen = !_inspectorOpen);
          }
        },
        onToggleLayers: () {
          Navigator.of(sheetContext).pop();
          setState(() => _layersOpen = !_layersOpen);
        },
        onRestoreAutosave: _restoreAutosave,
        hasAutosave: _recovery != null,
      ),
    );
  }

  /// 底栏「更多」：不常驻但常用的操作，免得它们挤满工具条。
  void _openMoreSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              leading: const Icon(Icons.redo),
              title: const Text('重做'),
              subtitle: const Text('Ctrl+Shift+Z'),
              enabled: _controller.canRedo,
              onTap: () {
                Navigator.of(sheetContext).pop();
                _actions.redo();
              },
            ),
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('导出 PNG'),
              subtitle: const Text('按内容范围渲染，2 倍像素密度'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _actions.exportPng();
              },
            ),
            ListTile(
              leading: const Icon(Icons.timeline),
              title: const Text('导出 SVG'),
              subtitle: const Text('矢量格式，可在 Figma / Illustrator 里编辑'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _actions.exportSvg();
              },
            ),
            ListTile(
              leading: const Icon(Icons.palette_outlined),
              title: const Text('画布底色'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _actions.chooseCanvasColor();
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _CanvasColorDialog extends StatelessWidget {
  const _CanvasColorDialog({required this.current});
  final Color current;

  @override
  Widget build(BuildContext context) {
    final subtle = WbTheme.subtleText(context);
    return AlertDialog(
      title: const Text('画布底色'),
      content: SizedBox(
        width: 372,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (final preset in kCanvasPresets)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: _presetCard(context, preset),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              '底色随文档保存：换主题不会改变它，导出图片时也会带上。',
              style: TextStyle(fontSize: 12, height: 1.55, color: subtle),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        MiuixTextButton(
          '取消',
          onPressed: () => Navigator.of(context).pop(),
          minWidth: 0,
          minHeight: 0,
          cornerRadius: 10,
          insideMargin: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          textStyle: const TextStyle(fontSize: 14),
        ),
      ],
    );
  }

  Widget _presetCard(BuildContext context, CanvasPreset preset) {
    final selected = preset.matches(current);
    final accent = WbTheme.activeColor(context);
    final subtle = WbTheme.subtleText(context);
    return MiuixPressable(
      onPressed: () => Navigator.of(context).pop(preset),
      borderRadius: BorderRadius.circular(10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 68,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: preset.color,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: selected ? accent : WbTheme.hairline(context),
                width: selected ? 2 : 1,
              ),
            ),
            // 勾的颜色按色卡自己算，不能用主题色：深色卡上白勾，浅色卡上墨勾。
            child: selected
                ? Icon(Icons.check_rounded,
                    size: 20, color: inkOnCanvas(preset.color))
                : null,
          ),
          const SizedBox(height: 7),
          Text(
            preset.name,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 2),
          Text(preset.hint, style: TextStyle(fontSize: 10.5, color: subtle)),
        ],
      ),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initial});

  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _text =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _text.text.trim();
    if (value.isEmpty) return;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('重命名白板'),
      content: SizedBox(
        width: 320,
        child: TextField(
          controller: _text,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(
            labelText: '名称',
            counterText: '',
          ),
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: <Widget>[
        MiuixTextButton(
          '取消',
          onPressed: () => Navigator.of(context).pop(),
          minWidth: 0,
          minHeight: 0,
          cornerRadius: 10,
          insideMargin: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          textStyle: const TextStyle(fontSize: 14),
        ),
        MiuixButton(
          onPressed: _submit,
          minWidth: 0,
          minHeight: 0,
          cornerRadius: 10,
          insideMargin: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          colors: MiuixButtonDefaults.buttonColorsPrimary(context),
          child: const Text('确定', style: TextStyle(fontSize: 14)),
        ),
      ],
    );
  }
}

/// 底栏「菜单」弹出的完整入口。
///
/// 从 TopBar 的 MenuAnchor 搬过来：菜单按钮下沉到底栏之后，弹层方向也要跟着
/// 变成「从下往上」。这里用分组列表而不是 MenuAnchor 的单个菜单项，是因为
/// 底部弹层有足够的高度容纳二十多项，不需要再嵌套子菜单（原来「视图与帮助」
/// 那一层子菜单就是为了绕开高度限制）。
class _MainMenuSheet extends StatelessWidget {
  const _MainMenuSheet({
    required this.controller,
    required this.actions,
    required this.onToggleInspector,
    required this.onToggleLayers,
    required this.onRestoreAutosave,
    required this.hasAutosave,
  });

  final EditorController controller;
  final WbActions actions;
  final VoidCallback onToggleInspector;
  final VoidCallback onToggleLayers;

  /// 顶栏删掉后，「恢复自动存档」从顶部提示条搬进菜单。
  final VoidCallback onRestoreAutosave;
  final bool hasAutosave;

  @override
  Widget build(BuildContext context) {
    final hasSelection = controller.selection.isNotEmpty;
    final subtle = WbTheme.subtleText(context);

    Widget group(String title, List<Widget> items) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.3,
                  color: subtle,
                ),
              ),
            ),
            ...items,
          ],
        );

    Widget item(
      IconData icon,
      String title,
      VoidCallback? onTap, {
      String? shortcut,
      bool danger = false,
    }) {
      final color = onTap == null
          ? subtle.withValues(alpha: 0.4)
          : (danger ? const Color(0xFFE03131) : null);
      return ListTile(
        dense: true,
        leading: Icon(icon, size: 19, color: color),
        title: Text(title, style: TextStyle(fontSize: 13.5, color: color)),
        trailing: shortcut == null
            ? null
            : Text(shortcut, style: TextStyle(fontSize: 11, color: subtle)),
        onTap: onTap == null
            ? null
            : () {
                Navigator.of(context).pop();
                onTap();
              },
      );
    }

    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // 顶栏删掉之后，文档名总得有个地方能看到。放在菜单顶部：
            // 它本来就是「文件」这组信息的头，点一下还能直接改名。
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      controller.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: WbTheme.fontFamily,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: WbTheme.onChrome(context),
                      ),
                    ),
                  ),
                  if (controller.dirty)
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: WbTheme.activeColor(context),
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
            ),
            group('文件', <Widget>[
              item(Icons.note_add_outlined, '新建', actions.newDocument, shortcut: 'Ctrl+N'),
              item(Icons.folder_open_outlined, '打开…', actions.openDocument, shortcut: 'Ctrl+O'),
              if (hasAutosave)
                item(Icons.restore, '恢复自动存档…', onRestoreAutosave),
              item(Icons.drive_file_rename_outline, '重命名…', actions.renameDocument),
              item(Icons.save_outlined, '保存', actions.save, shortcut: 'Ctrl+S'),
              item(Icons.save_as_outlined, '另存为…', actions.saveAs, shortcut: 'Ctrl+Shift+S'),
              item(Icons.image_outlined, '导出 PNG…', actions.exportPng, shortcut: 'Ctrl+E'),
              item(Icons.timeline, '导出 SVG…', actions.exportSvg),
              item(Icons.add_photo_alternate_outlined, '插入图片…', actions.importImage),
              item(Icons.videocam_outlined, '视频展台…', actions.openStage, shortcut: 'Ctrl+Shift+V'),
            ]),
            group('编辑', <Widget>[
              item(Icons.undo, '撤销', controller.canUndo ? actions.undo : null, shortcut: 'Ctrl+Z'),
              item(Icons.redo, '重做', controller.canRedo ? actions.redo : null, shortcut: 'Ctrl+Shift+Z'),
              item(Icons.content_cut, '剪切', hasSelection ? actions.cutSelection : null, shortcut: 'Ctrl+X'),
              item(Icons.content_copy, '复制', hasSelection ? actions.copySelection : null, shortcut: 'Ctrl+C'),
              item(Icons.content_paste, '粘贴', actions.paste, shortcut: 'Ctrl+V'),
              item(Icons.copy_all_outlined, '创建副本', hasSelection ? actions.duplicateSelection : null, shortcut: 'Ctrl+D'),
              item(Icons.delete_outline, '删除', hasSelection ? actions.deleteSelection : null, shortcut: 'Del', danger: true),
              item(Icons.select_all, '全选', actions.selectAll, shortcut: 'Ctrl+A'),
              item(Icons.palette_outlined, '画布底色…', actions.chooseCanvasColor),
            ]),
            group('视图', <Widget>[
              item(Icons.grid_on, controller.showGrid ? '隐藏网格' : '显示网格', actions.toggleGrid, shortcut: 'Ctrl+G'),
              item(Icons.straighten, controller.snapToGrid ? '关闭吸附' : '吸附到网格', actions.toggleSnap, shortcut: 'Ctrl+Shift+G'),
              item(Icons.align_horizontal_left, controller.smartGuides ? '关闭智能参考线' : '开启智能参考线', actions.toggleGuides),
              item(Icons.tune, '属性面板', onToggleInspector, shortcut: 'Ctrl+Alt+P'),
              item(Icons.layers_outlined, '图层面板', onToggleLayers, shortcut: 'Ctrl+Shift+L'),
            ]),
            group('帮助', <Widget>[
              item(Icons.keyboard_outlined, '快捷键', actions.showShortcuts, shortcut: '?'),
              item(Icons.info_outline, '关于 wb-pro', actions.showAbout),
            ]),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

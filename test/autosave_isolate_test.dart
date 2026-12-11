import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:wb_pro/io/document.dart';
import 'package:wb_pro/model/element.dart';

WbDocument _document() => WbDocument(
      name: '自动保存测试',
      pan: const Offset(12, 34),
      zoom: 1.5,
      // 固定时间戳：两次编码才能逐字节比较。
      createdAt: DateTime.utc(2026, 1, 1),
      modifiedAt: DateTime.utc(2026, 1, 2),
      elements: <WbElement>[
        StrokeElement(
          id: 'el-1',
          frame: const Rect.fromLTWH(0, 0, 100, 20),
          points: const <Offset>[Offset(0, 10), Offset(100, 10)],
          color: const Color(0xFF112233),
          strokeWidth: 3,
          highlighter: true,
        ),
        TextElement(
          id: 'el-2',
          frame: const Rect.fromLTWH(0, 40, 200, 30),
          text: '课堂笔记',
          color: const Color(0xFF000000),
        ),
        ImageElement(
          id: 'el-3',
          frame: const Rect.fromLTWH(0, 80, 10, 10),
          bytes: Uint8List.fromList(<int>[137, 80, 78, 71, 1, 2, 3]),
          mimeType: 'image/png',
        ),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('文档能在后台 isolate 里完成编码，结果与主线程一致', () async {
    final document = _document();
    final expected = document.encode();

    final background = await Isolate.run(() => document.encode());

    expect(background, expected);
    // 编码结果必须还能解析回来：跨 isolate 的过程中不能丢字段。
    final decoded = WbDocument.decode(background).document;
    expect(decoded.elements.length, 3);
    expect(decoded.pan, const Offset(12, 34));
    expect(decoded.zoom, 1.5);
    expect((decoded.elements.first as StrokeElement).highlighter, isTrue);
  });

  test('加载后的不可变元素列表同样能送进 isolate', () async {
    final decoded = WbDocument.decode(_document().encode()).document;
    final json = await Isolate.run(() => decoded.encode());
    expect(json, isNotEmpty);
  });
}

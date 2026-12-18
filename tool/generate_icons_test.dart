// 用应用内的矢量标志渲染启动图标：
//   flutter test tool/generate_icons_test.dart && python tool/make_icons.py
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memoisle/ui/widgets/island_logo.dart';

Future<void> _render(WidgetTester tester, Widget child, double size, String path) async {
  final key = GlobalKey();
  tester.view.physicalSize = Size(size, size);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: RepaintBoundary(key: key, child: SizedBox(width: size, height: size, child: child))),
  ));
  await tester.pump();
  final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  });
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes!);
}

void main() {
  testWidgets('render icons', (tester) async {
    // iOS：方形、不透明。
    await _render(tester, const IslandLogo(size: 1024, square: true, dark: false), 1024, 'build/icons/square.png');
    // Android 自适应图标前景：108dp 画布，标志位于 66dp 安全区内。
    await _render(
      tester,
      const Center(child: IslandLogo(size: 1024 * 66 / 108, dark: false)),
      1024,
      'build/icons/foreground.png',
    );
    // Android 7.x 旧式圆形图标。
    await _render(tester, const Center(child: IslandLogo(size: 1024 * 44 / 48, dark: false)), 1024, 'build/icons/legacy.png');
    addTearDown(tester.view.reset);
  });
}

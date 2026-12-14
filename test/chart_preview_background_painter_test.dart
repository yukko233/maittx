import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/page/chart_preview_page.dart';

Future<int> _centerAlpha({required bool showBackgroundMedia}) async {
  const size = ui.Size(10, 10);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  SimaiChartBackgroundPainter(
    judgmentLineDesign: 'blind',
    mirrorMode: 'none',
    showBackgroundMedia: showBackgroundMedia,
    sensorImage: null,
  ).paint(canvas, size);
  final image = await recorder.endRecording().toImage(10, 10);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  return data!.getUint8((5 * 10 + 5) * 4 + 3);
}

void main() {
  test('封面或视频启用时谱面背景保留透明度', () async {
    expect(await _centerAlpha(showBackgroundMedia: true), 0x99);
  });

  test('没有背景媒体时谱面背景保持不透明黑色', () async {
    expect(await _centerAlpha(showBackgroundMedia: false), 0xff);
  });
}

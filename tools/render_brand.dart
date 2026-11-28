// Run with flutter test tools/render_brand.dart to render code-native artwork.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/widgets/planner_brand.dart';

void main() {
  test('render calendar icon', () async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 512, 512),
      Paint()..color = const Color(0xFFE8F2FF),
    );
    canvas.translate(25, 25);
    const PlannerMark().paint(canvas, const Size(462, 462));
    final image = await recorder.endRecording().toImage(512, 512);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('assets/app_logo.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/screens/home_screen.dart';
import 'package:tta_scheduler/widgets/virtual_document_editor.dart';
import 'package:tta_scheduler/engine/firestore_service.dart';
import 'package:tta_scheduler/screens/memo_board_screen.dart';
import 'package:tta_scheduler/screens/alarm_center_screen.dart';

void main() {
  testWidgets(
    'unarchive moves a recovered record once and preserves both sources',
    (tester) async {
      final f = File('build/diagnostics/loaded-document.json');
      if (!f.existsSync()) return;
      final d = jsonDecode(f.readAsStringSync()) as Map;
      final a = FirestoreService.safeParseArchives(d['archives']);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            preview: true,
            initialText: d['text'] as String,
            initialArchives: a,
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester
          .widget<VirtualDocumentEditor>(find.byType(VirtualDocumentEditor))
          .controller
          .selection = const TextSelection.collapsed(
        offset: 0,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(a.first['title']!));
      await tester.pumpAndSettle();
      final button = find.ancestor(
        of: find.text('다시 에디터로 꺼내기').first,
        matching: find.byType(OutlinedButton),
      );
      final restore = tester.widget<OutlinedButton>(button.first).onPressed!;
      restore();
      restore();
      await tester.pumpAndSettle();
      final c = tester
          .widget<VirtualDocumentEditor>(find.byType(VirtualDocumentEditor))
          .controller;
      expect(c.text, '${a.first['content']}\n\n${d['text']}');
      expect(find.text(a.first['title']!), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('full shell panels handle real recovered text and archives', (
    tester,
  ) async {
    final f = File('build/diagnostics/loaded-document.json');
    if (!f.existsSync()) return;
    final d = jsonDecode(f.readAsStringSync()) as Map;
    final a = FirestoreService.safeParseArchives(d['archives']);
    FirestoreService.updateActiveData(d['text'] as String, a);
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: IndexedStack(
          index: 0,
          children: [
            HomeScreen(
              preview: true,
              initialText: d['text'] as String,
              initialArchives: a,
            ),
            const MemoBoardScreen(),
            const AlarmCenterScreen(),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    debugPrint('shellRss: ${ProcessInfo.currentRss}');
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'restored document can seek to end and edit without repeated seeks',
    (tester) async {
      final f = File('build/recovery/text.txt');
      final text = f.existsSync()
          ? f.readAsStringSync()
          : List.generate(
              100,
              (i) => '2026년 7월 ${i % 28 + 1}일\n09시 공부\n${'설명\n' * 10}',
            ).join();
      final c = TextEditingController(text: text);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VirtualDocumentEditor(
              controller: c,
              style: const TextStyle(fontSize: 15),
            ),
          ),
        ),
      );
      c.selection = TextSelection.collapsed(offset: text.length);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      expect(find.byType(TextField).evaluate().length, lessThan(20));
      debugPrint(
        'rss: ${ProcessInfo.currentRss}, fields: ${find.byType(TextField).evaluate().length}',
      );
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
  testWidgets('restored source loads in editor', (tester) async {
    final f = File('build/recovery/text.txt');
    if (!f.existsSync()) return;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(preview: true, initialText: f.readAsStringSync()),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

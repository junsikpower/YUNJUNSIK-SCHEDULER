import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:tta_scheduler/engine/archive_insertion.dart';
import 'package:tta_scheduler/screens/home_screen.dart';
import 'package:tta_scheduler/widgets/virtual_document_editor.dart';

void main() {
  testWidgets('restore button inserts at the caret left in the middle of the editor', (tester) async {
    const source='2026년 4월 11일\n09시 일정\n\n2026년 10월 30일\n10시 일정';
    const content='2026년 7월 10일\n09시 보관 일정';
    await tester.pumpWidget(const MaterialApp(home:HomeScreen(preview:true,initialText:source,
      initialArchives:[{'title':'복원 대상','content':content}])));
    await tester.pumpAndSettle();
    final c=tester.widget<VirtualDocumentEditor>(find.byType(VirtualDocumentEditor)).controller;
    final at=source.indexOf('2026년 10월');
    c.selection=TextSelection.collapsed(offset:at);
    await tester.pumpAndSettle();
    await tester.tap(find.text('복원 대상'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('다시 에디터로 꺼내기'));
    await tester.tap(find.text('다시 에디터로 꺼내기'));
    await tester.pumpAndSettle();
    expect(c.text,'${source.substring(0,at)}$content\n\n${source.substring(at)}');
    expect(find.text('복원 대상'),findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  test('middle caret preserves both sides and the archive verbatim', () {
    final r = insertArchiveAtCaret('앞쪽 일정\n\n뒤쪽 일정', '복원할 일정', 7);
    expect(r.text, '앞쪽 일정\n\n복원할 일정\n\n뒤쪽 일정');
    expect(r.start, 7);
  });
  test('no caret appends instead of moving all records to the beginning', () {
    final r = insertArchiveAtCaret('기존 일정', '보관 기록', -1);
    expect(r.text, '기존 일정\n\n보관 기록');
  });
  test('start caret inserts before existing text', () {
    final r = insertArchiveAtCaret('기존 일정', '보관 기록', 0);
    expect(r.text, '보관 기록\n\n기존 일정');
    expect(r.start, 0);
  });
  test('caret within a line inserts without deleting either fragment', () {
    final r = insertArchiveAtCaret('앞뒤', '기록', 1);
    expect(r.text, '앞\n\n기록\n\n뒤');
  });
}

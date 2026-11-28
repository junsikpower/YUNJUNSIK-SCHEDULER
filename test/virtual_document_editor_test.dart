import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/widgets/virtual_document_editor.dart';

void main() {
  test('sections preserve exact CRLF, spaces, memo fences and final newline', () {
    const text =
        '2026년 10월 30일\r\n09시 공부  \r\n```메모\n2026년 11월 1일\n```\n2026년 11월 2일\n10시 운동\n';
    final sections = splitDocumentSections(text);
    expect(sections.map((s) => s.text).join(), text);
    expect(sections.length, 2);
  });
  testWidgets('365 dates only lay out visible editors', (tester) async {
    final controller = TextEditingController(
      text: List.generate(365, (i) {
        final d = DateTime(2026, 1, 1).add(Duration(days: i));
        return '${d.year}년 ${d.month}월 ${d.day}일\n09시 ${'공부 계획 설명\n' * 15}';
      }).join('\n'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VirtualDocumentEditor(
            controller: controller,
            style: const TextStyle(fontSize: 15),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TextField).evaluate().length, lessThan(12));
    final first = find.byType(TextField).first;
    await tester.enterText(first, '2026년 1월 1일\n09시 새 계획\n');
    expect(controller.text, startsWith('2026년 1월 1일\n09시 새 계획\n'));
    expect(controller.text, contains('2026년 12월 31일'));
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
  testWidgets('IME composing range is preserved in master source', (
    tester,
  ) async {
    final controller = TextEditingController(text: '2026년 10월 30일\n');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VirtualDocumentEditor(
            controller: controller,
            style: const TextStyle(),
          ),
        ),
      ),
    );
    final field = tester.widget<TextField>(find.byType(TextField).first);
    field.controller!.value = const TextEditingValue(
      text: '안녕하',
      selection: TextSelection.collapsed(offset: 3),
      composing: TextRange(start: 2, end: 3),
    );
    expect(controller.value.composing, const TextRange(start: 2, end: 3));
    expect(controller.text, '안녕하');
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}

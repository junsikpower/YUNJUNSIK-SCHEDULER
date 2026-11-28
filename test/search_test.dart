import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/screens/home_screen.dart';

void main() {
  testWidgets('global search includes archives even when current source matches', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: HomeScreen(preview: true,
      initialText: '2026년 10월 30일\n09시 기상',
      initialArchives: [{'title': '예전 계획', 'content': '2026년 10월 29일\n08시 기상'}])));
    await tester.pumpAndSettle();
    final search = find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == '계획·보관 기록 검색');
    await tester.enterText(search, '기상');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('전체 기록 검색 · 2개'), findsOneWidget);
    expect(find.text('본문 1번째 결과'), findsOneWidget);
    expect(find.text('보관: 예전 계획'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

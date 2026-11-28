import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tta_scheduler/screens/home_screen.dart';
import 'package:tta_scheduler/widgets/virtual_document_editor.dart';

void main() {
  const source = '2026년 10월 30일 계획\n09시 공부\n\n2026년 10월 31일 계획\n10시 산책';
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('empty protected drafts opens an explanatory dialog', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: HomeScreen(preview: true, initialText: source)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('문서 도구'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('동시 수정 때 보호한 초안'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('아직 보호한 초안이 없어요'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('switching selection mode preserves the complete source', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: HomeScreen(preview: true, initialText: source)));
    await tester.pumpAndSettle();
    final controller = tester.widget<VirtualDocumentEditor>(find.byType(VirtualDocumentEditor)).controller;
    await tester.tap(find.byTooltip('문서 도구'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('여러 날짜를 한 번에 선택하기'));
    await tester.pumpAndSettle();
    expect(find.byType(VirtualDocumentEditor), findsNothing);
    expect(controller.text, source);
    expect(find.text('전체 선택 모드 · 여러 날짜를 한 번에 선택'), findsOneWidget);
    await tester.tap(find.byTooltip('문서 도구'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('빠른 편집으로 돌아가기'));
    await tester.pumpAndSettle();
    expect(find.byType(VirtualDocumentEditor), findsOneWidget);
    expect(controller.text, source);
    await tester.pumpWidget(const SizedBox());
  });
}

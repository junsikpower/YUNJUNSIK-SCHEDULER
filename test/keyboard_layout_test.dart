import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/screens/home_screen.dart';
import 'package:tta_scheduler/theme/app_theme.dart';
import 'package:tta_scheduler/widgets/mobile_workspace.dart';
import 'package:tta_scheduler/widgets/virtual_document_editor.dart';

void main() {
  const source = '2026년 10월 30일 계획\n09시 공부\n10시 산책';
  const archives = [
    {'title': '이전 보관 기록 하나', 'content': '2026년 7월 10일\n09시 기록'},
    {'title': '이전 보관 기록 둘', 'content': '2026년 8월 8일\n10시 기록'},
  ];

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme.copyWith(platform: TargetPlatform.android),
        home: const MobileWorkspace(
          body: HomeScreen(
            preview: true,
            initialText: source,
            initialArchives: archives,
          ),
          bottomNavigationBar: SizedBox(height: 72, child: Text('하단 메뉴')),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final whole in [false, true]) {
    testWidgets(
      '${whole ? 'whole' : 'fast'} editor keeps focus and composing text while keyboard hides chrome',
      (tester) async {
        await open(tester);
        final master = tester
            .widget<VirtualDocumentEditor>(find.byType(VirtualDocumentEditor))
            .controller;
        if (whole) {
          await tester.tap(find.byTooltip('문서 도구'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('여러 날짜를 한 번에 선택하기'));
          await tester.pumpAndSettle(const Duration(seconds: 6));
        }
        final input = find
            .descendant(
              of: find.byKey(const ValueKey('document-input')),
              matching: find.byType(EditableText),
            )
            .first;
        await tester.tap(input);
        await tester.pump();
        expect(tester.widget<EditableText>(input).readOnly, isTrue);
        expect(tester.testTextInput.isVisible, isFalse);
        await tester.tap(input);
        await tester.pump();
        expect(tester.widget<EditableText>(input).readOnly, isFalse);
        await tester.showKeyboard(input);
        final editable = tester.widget<EditableText>(input);
        final focus = editable.focusNode;
        final composing = TextEditingValue(
          text: '$source\n하',
          selection: TextSelection.collapsed(offset: source.length + 2),
          composing: TextRange(
            start: source.length + 1,
            end: source.length + 2,
          ),
        );
        tester.testTextInput.updateEditingValue(composing);
        await tester.pump();
        tester.view.viewInsets = const FakeViewPadding(bottom: 450);
        await tester.pumpAndSettle();

        expect(find.text('계획·보관 기록 검색'), findsNothing);
        expect(find.text('나의 계획 노트'), findsNothing);
        expect(find.text(archives.first['title']!), findsNothing);
        expect(find.text('하단 메뉴'), findsNothing);
        expect(find.byType(AppBar), findsNothing);
        final bounds = tester.getRect(
          find.byKey(const ValueKey('document-input')),
        );
        expect(bounds.top, 24);
        expect(bounds.bottom, 465);
        expect(bounds.height, greaterThan(400));
        expect(focus.hasFocus, isTrue);
        expect(tester.widget<EditableText>(input).focusNode, same(focus));
        expect(master.value, composing);
        expect(tester.takeException(), isNull);

        tester.testTextInput.updateEditingValue(
          composing.copyWith(
            text: '$source\n하늘',
            selection: TextSelection.collapsed(offset: source.length + 3),
            composing: TextRange.empty,
          ),
        );
        await tester.pumpAndSettle();
        tester.view.viewInsets = const FakeViewPadding();
        await tester.pumpAndSettle();
        expect(find.text('계획·보관 기록 검색'), findsOneWidget);
        expect(find.text('나의 계획 노트'), findsOneWidget);
        expect(find.text(archives.first['title']!), findsOneWidget);
        expect(find.text('하단 메뉴'), findsOneWidget);
        expect(master.text, '$source\n하늘');
        expect(tester.widget<EditableText>(input).readOnly, isTrue);
        expect(focus.hasFocus, isTrue);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('search remains available when the keyboard belongs to search', (
    tester,
  ) async {
    await open(tester);
    final search = find.widgetWithText(TextField, '계획·보관 기록 검색');
    await tester.showKeyboard(search);
    tester.view.viewInsets = const FakeViewPadding(bottom: 450);
    await tester.pumpAndSettle();
    await tester.enterText(search, '공부');
    expect(find.text('공부'), findsOneWidget);
    expect(find.byType(AppBar), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('caret near the end of a long section remains above the keyboard', (
    tester,
  ) async {
    await open(tester);
    final master = tester
        .widget<VirtualDocumentEditor>(find.byType(VirtualDocumentEditor))
        .controller;
    final longText =
        '2026년 10월 30일 계획\n${List.generate(100, (i) => '${i + 1}번째 계획 기록').join('\n')}';
    master.value = TextEditingValue(
      text: longText,
      selection: TextSelection.collapsed(offset: longText.length),
    );
    await tester.pumpAndSettle();
    final input = find
        .descendant(
          of: find.byKey(const ValueKey('document-input')),
          matching: find.byType(EditableText),
        )
        .first;
    final visiblePoint = tester
        .getRect(input)
        .intersect(tester.getRect(find.byKey(const ValueKey('document-input'))))
        .center;
    await tester.tapAt(visiblePoint);
    await tester.pump();
    await tester.tapAt(visiblePoint);
    await tester.pump();
    expect(tester.widget<EditableText>(input).readOnly, isFalse);
    await tester.showKeyboard(input);
    master.selection = TextSelection.collapsed(offset: longText.length);
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 450);
    await tester.pumpAndSettle();
    final editable = tester.state<EditableTextState>(input).renderEditable;
    final caret = editable.localToGlobal(
      editable
          .getLocalRectForCaret(TextPosition(offset: longText.length))
          .bottomLeft,
    );
    expect(caret.dy, lessThanOrEqualTo(465));
    expect(caret.dy, greaterThan(24));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

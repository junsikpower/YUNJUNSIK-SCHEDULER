import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/engine/firestore_service.dart';
import 'package:tta_scheduler/screens/memo_board_screen.dart';
import 'package:tta_scheduler/theme/app_theme.dart';

void main() {
  testWidgets(
    'all archive sections open and show selectable memos on a phone',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      FirestoreService.updateActiveData('2026년 10월 30일\n```현재 메모```', [
        {'title': '첫 보관 섹션', 'content': '2026년 7월 10일\n```첫 번째 보관 메모```'},
        {'title': '둘째 보관 섹션', 'content': '2026년 8월 8일\n```둘째 보관 메모```'},
      ]);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.theme, home: const MemoBoardScreen()),
      );
      await tester.pumpAndSettle();
      for (final (title, memo) in [
        ('첫 보관 섹션', '첫 번째 보관 메모'),
        ('둘째 보관 섹션', '둘째 보관 메모'),
      ]) {
        await tester.ensureVisible(find.text(title));
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(memo), findsOneWidget);
        expect(
          find.ancestor(
            of: find.text(memo),
            matching: find.byType(SelectionArea),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        expect(find.text(memo), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'duplicate archive titles and long memo headings fit at large text size',
    (tester) async {
      tester.view.physicalSize = const Size(320, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const title = '2026년 4월 11일 ~ 2026년 8월 7일 기록';
      FirestoreService.updateActiveData('', [
        {'title': title, 'content': '2026년 7월 10일 계획\n```첫 메모```'},
        {'title': title, 'content': '2026년 8월 8일 계획\n```둘째 메모```'},
      ]);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: const MemoBoardScreen(),
        ),
      );
      await tester.pumpAndSettle();
      for (final tile
          in find
              .byType(ExpansionTile)
              .evaluate()
              .map((e) => e.widget.key!)
              .toList()) {
        await tester.ensureVisible(find.byKey(tile));
        await tester.tap(
          find.descendant(of: find.byKey(tile), matching: find.text(title)),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      expect(find.text('첫 메모'), findsOneWidget);
      expect(find.text('둘째 메모'), findsOneWidget);
      FirestoreService.updateActiveData('2026년 10월 30일\n```갱신된 현재 메모```', []);
      await tester.pumpAndSettle();
      expect(find.text('갱신된 현재 메모'), findsOneWidget);
      expect(find.byType(ExpansionTile), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

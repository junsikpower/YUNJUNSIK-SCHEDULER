import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/screens/home_screen.dart';
import 'package:tta_scheduler/theme/app_theme.dart';
import 'package:tta_scheduler/widgets/mobile_workspace.dart';

void main() {
  for (final (size, keyboard) in [
    (const Size(1280, 850), false),
    (const Size(412, 915), false),
    (const Size(412, 915), true),
  ]) {
    testWidgets('editor fits ${size.width.toInt()}px viewport keyboard=$keyboard', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.binding.setSurfaceSize(size);
      final font = File(r'C:\Windows\Fonts\malgun.ttf');
      var theme = AppTheme.theme;
      if (font.existsSync()) {
        final loader = FontLoader('PreviewKorean')
          ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())));
        await loader.load();
        theme = theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: 'PreviewKorean'),
          appBarTheme: theme.appBarTheme.copyWith(
            titleTextStyle: theme.appBarTheme.titleTextStyle?.copyWith(
              fontFamily: 'PreviewKorean',
            ),
          ),
        );
      }
      // Load the active SDK's glyphs in portable/isolated test builds too.
      final sdk = Platform.environment['FLUTTER_ROOT'] ?? r'C:\flutter';
      final icons = File(
        '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      );
      if (icons.existsSync()) {
        await (FontLoader('MaterialIcons')..addFont(
              Future.value(ByteData.sublistView(icons.readAsBytesSync())),
            ))
            .load();
      }
      final home = HomeScreen(
        preview: true,
        initialArchives: keyboard
            ? const [
                {'title': '이전 보관 기록', 'content': '2026년 7월 10일\n09시 보관 일정'},
              ]
            : const [],
        initialText:
            '2026년 10월 30일 계획\n09시~10시30분 3d프린터 공부\n10시30분~12시 책 읽고 정리하기\n```\n오늘은 서두르지 않고 한 가지씩.\n준비물: 공책, 연필\n```\n13시~15시 나만의 작은 프로젝트\n23시~12시 하루 마무리\n\n2026년 10월 31일 계획\n08시30분 가볍게 산책\n09시~11시 새로운 아이디어 정리',
      );
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          home: keyboard
              ? MobileWorkspace(
                  bottomNavigationBar: const SizedBox(height: 64),
                  body: home,
                )
              : home,
        ),
      );
      await tester.pumpAndSettle();
      if (keyboard) {
        await tester.showKeyboard(
          find
              .descendant(
                of: find.byKey(const ValueKey('document-input')),
                matching: find.byType(EditableText),
              )
              .first,
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 450);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          'goldens/editor-${size.width.toInt()}${keyboard ? '-keyboard' : ''}.png',
        ),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.binding.setSurfaceSize(null);
    });
  }
}

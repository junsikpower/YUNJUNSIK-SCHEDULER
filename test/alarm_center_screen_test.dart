import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/engine/firestore_service.dart';
import 'package:tta_scheduler/screens/alarm_center_screen.dart';

void main() {
  testWidgets('expired reservations disappear without an updated schedule', (
    tester,
  ) async {
    var now = DateTime(2026, 11, 29, 18, 59, 59);
    FirestoreService.updateActiveData(
      '2026년 11월 29일\n18:30~19:00 식사\n19:45~20:30 정리',
    );
    addTearDown(() => FirestoreService.updateActiveData(''));
    await tester.pumpWidget(
      MaterialApp(home: AlarmCenterScreen(clock: () => now)),
    );
    expect(find.text('18:30~19:00 식사 시간 종료'), findsOneWidget);
    expect(find.text('19:45~20:30 정리'), findsOneWidget);

    now = DateTime(2026, 11, 29, 19, 30);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('18:30~19:00 식사 시간 종료'), findsNothing);
    expect(find.text('19:45~20:30 정리'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

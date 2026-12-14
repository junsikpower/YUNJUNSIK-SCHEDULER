import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/engine/notification_service.dart';
import 'package:tta_scheduler/engine/plan_completion.dart';
import 'package:tta_scheduler/engine/schedule_events.dart';
import 'package:tta_scheduler/screens/alarm_center_screen.dart';

void main() {
  testWidgets('the center shows completion status without editable controls', (
    tester,
  ) async {
    final now = DateTime(2099, 11, 29, 12);
    PlanCompletion.checklist.value = [
      (id: 1, time: now, label: '확인 전', done: false),
      (id: 2, time: now, label: '완료한 계획', done: true),
    ];
    addTearDown(() => PlanCompletion.checklist.value = []);
    await tester.pumpWidget(
      MaterialApp(home: AlarmCenterScreen(clock: () => now)),
    );
    expect(find.text('계획 완료 현황'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    await tester.tap(find.text('확인 전'));
    await tester.pump();
    expect(PlanCompletion.checklist.value.first.done, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('expired reservations disappear without an updated schedule', (
    tester,
  ) async {
    var now = DateTime(2099, 11, 29, 18, 59, 59);
    NotificationService.resetForTesting(DateTime.now());
    await NotificationService.scheduleDocument(
      '2099년 11월 29일\n18:30~19:00 식사\n19:45~20:30 정리',
      [],
    );
    addTearDown(() => NotificationService.resetForTesting(DateTime.now()));
    await tester.pumpWidget(
      MaterialApp(home: AlarmCenterScreen(clock: () => now)),
    );
    expect(find.text('18:30~19:00 식사 시간 종료'), findsOneWidget);
    expect(find.text('19:45~20:30 정리'), findsOneWidget);

    now = DateTime(2099, 11, 29, 19, 30);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('18:30~19:00 식사 시간 종료'), findsNothing);
    expect(find.text('19:45~20:30 정리'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('latest saved edit replaces the open center timetable', (
    tester,
  ) async {
    final now = DateTime(2099, 1, 1, 7, 30);
    NotificationService.resetForTesting(DateTime.now());
    addTearDown(() => NotificationService.resetForTesting(DateTime.now()));
    String plan(String hour) =>
        '2099년 1월 1일\n$hour~10:00 테스트 계획\n'
        '2099년 1월 2일\n09:00~10:00 내일 계획';
    await NotificationService.scheduleDocument(plan('09:00'), []);
    await tester.pumpWidget(
      MaterialApp(home: AlarmCenterScreen(clock: () => now)),
    );
    expect(find.text('09:00~10:00 테스트 계획'), findsWidgets);

    final first = NotificationService.scheduleDocument(plan('08:00'), []);
    final last = NotificationService.scheduleDocument(plan('08:15'), []);
    await Future.wait([first, last]);
    await tester.pump();
    expect(find.text('09:00~10:00 테스트 계획'), findsNothing);
    expect(find.text('08:00~10:00 테스트 계획'), findsNothing);
    expect(find.text('08:15~10:00 테스트 계획'), findsWidgets);
    final starts = NotificationService.scheduledEvents.value.where(
      (event) => event.time.day == 1 && event.title == scheduleStartTitle,
    );
    expect(starts.map((event) => (event.time.hour, event.time.minute)), [
      (8, 15),
    ]);
    final tomorrow = NotificationService.scheduledEvents.value.where(
      (event) => event.time.day == 2 && event.time.hour == 9,
    );
    expect(tomorrow, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

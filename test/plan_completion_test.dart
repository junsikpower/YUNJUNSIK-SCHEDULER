import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/engine/plan_completion.dart';
import 'package:tta_scheduler/engine/schedule_events.dart';
import 'package:tta_scheduler/engine/schedule_parser.dart';
import 'package:tta_scheduler/widgets/plan_checklist.dart';

void main() {
  testWidgets('a narrow alarm dialog shows the previous plan as a checkbox', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 620));
    addTearDown(() async {
      PlanCompletion.checklist.value = [];
      await tester.binding.setSurfaceSize(null);
    });
    final alarmTime = DateTime(2026, 11, 29, 10);
    PlanCompletion.checklist.value = [
      (id: 1, time: DateTime(2026, 11, 29, 9), label: '지난 계획', done: false),
      (id: 2, time: alarmTime, label: '현재 계획', done: false),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AlertDialog(
                  scrollable: true,
                  title: const Text('현재 계획'),
                  content: PlanChecklist(before: alarmTime),
                ),
              ),
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    final checkbox = tester.widget<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect((checkbox.title as Text).data, '지난 계획');
    expect(checkbox.value, isFalse);
    expect(find.text('현재 계획'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('only earlier, elapsed plans from the same day appear in an alarm', () {
    final events = buildScheduleEvents(
      ScheduleParser.parse('''
2026년 11월 28일
18시 전날 계획
2026년 11월 29일
08시~10시 정리
09시 읽기
11시 산책
'''),
    );
    List<String> due(DateTime now, {ScheduleEvent? before}) =>
        completedTimeChecklist(
          events,
          now,
          before: before,
        ).map((e) => e.body).toList();
    final nextStart = events.firstWhere((e) => e.body == '09시 읽기');
    final last = events.firstWhere((e) => e.body == '11시 산책');
    expect(due(DateTime(2026, 11, 29, 8, 59)), isEmpty);
    expect(due(nextStart.time, before: nextStart), ['08시~10시 정리']);
    expect(due(last.time, before: last), ['08시~10시 정리', '09시 읽기']);
    expect(due(last.time), ['08시~10시 정리', '09시 읽기', '11시 산책']);
    expect(due(DateTime(2026, 11, 30)), isEmpty);
  });
}

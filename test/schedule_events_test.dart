import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/engine/schedule_parser.dart';
import 'package:tta_scheduler/engine/schedule_events.dart';

void main() {
  test(
    'a plan starting at the same time as another ends wins the display slot',
    () {
      final events = buildScheduleEvents(
        ScheduleParser.parse('2026년 10월 30일\n09시~10시 공부\n10시~11시 운동'),
      );
      final due = selectDueEvents(
        events,
        DateTime(2026, 10, 30, 9, 59),
        DateTime(2026, 10, 30, 10),
      );
      expect(due.single.title, '지금 할 계획');
      expect(due.single.body, contains('운동'));
    },
  );
  List<ScheduleEvent> sample() => buildScheduleEvents(
    ScheduleParser.parse(
      '2026년 10월 30일\n09시~10시 공부\n11시~12시 운동\n2026년 11월 1일\n08시 3d프린터',
    ),
  );
  test('includes every date, including gaps after tomorrow', () {
    expect(sample().any((e) => e.time == DateTime(2026, 11, 1, 8)), isTrue);
  });
  test('stable identity survives elapsed events and extra dates', () {
    final first = sample();
    final second = buildScheduleEvents(
      ScheduleParser.parse(
        '2026년 10월 29일\n08시 과거 계획\n2026년 10월 30일\n09시~10시 공부\n11시~12시 운동\n2026년 11월 1일\n08시 3d프린터',
      ),
    );
    for (final e in first) {
      expect(
        second.singleWhere((n) => n.time == e.time && n.body == e.body).id,
        e.id,
      );
    }
    expect(first.map((e) => e.id).toSet().length, first.length);
  });
  test('wake selects latest ordinary and independent digest', () {
    final due = selectDueEvents(
      sample(),
      DateTime(2026, 10, 30, 8),
      DateTime(2026, 10, 30, 13),
    );
    expect(due.where((e) => !e.isDigest), hasLength(1));
    expect(due.last.time, DateTime(2026, 10, 30, 12));
    expect(due.where((e) => e.isDigest), hasLength(1));
  });
  test('checkpoint prevents replay and ignores future alarms', () {
    final now = DateTime(2026, 10, 30, 13);
    expect(selectDueEvents(sample(), now, now), isEmpty);
    expect(
      selectDueEvents(sample(), now, now.add(const Duration(seconds: 1))),
      isEmpty,
    );
  });
  test('duplicate archive entries do not create duplicate alarms', () {
    final plans = ScheduleParser.parse('2026년 10월 30일\n09시 공부');
    expect(
      buildScheduleEvents([...plans, ...plans]).length,
      buildScheduleEvents(plans).length,
    );
  });
  test('midnight event has actual next-day date', () {
    final e = buildScheduleEvents(
      ScheduleParser.parse('2026년 10월 30일\n23시~12시 휴식'),
    );
    expect(e.last.time, DateTime(2026, 10, 31));
  });

  test('an overnight checklist stays with its heading through the handoff', () {
    final events = buildScheduleEvents(
      ScheduleParser.parse('''
2026년 11월 29일
22시 정리
23시~01시 마무리
2026년 11월 30일
09시~10시 산책
'''),
    );
    final midnight = DateTime(2026, 11, 30, 0, 30);
    final end = DateTime(2026, 11, 30, 1);
    final handoff = DateTime(2026, 11, 30, 8);
    List<String> checklist(DateTime now) =>
        completedTimeChecklist(events, now).map((event) => event.body).toList();

    expect(checklistSection(events, midnight), DateTime(2026, 11, 29));
    expect(checklist(midnight), ['22시 정리']);
    expect(checklist(end), ['22시 정리', '23시~01시 마무리']);
    expect(
      retainedScheduleEvents(events, midnight)
          .where((event) => event.title == scheduleStartTitle)
          .map((event) => event.toJson()['sectionDay']),
      ['2026-11-29', '2026-11-29', '2026-11-30'],
    );
    expect(checklistSection(events, handoff), DateTime(2026, 11, 30));
    expect(checklist(handoff), isEmpty);
    expect(checklist(DateTime(2026, 11, 30, 10)), ['09시~10시 산책']);
  });

  test('a following section can take over after midnight', () {
    final events = buildScheduleEvents(
      ScheduleParser.parse('''
2026년 11월 29일
22시~23시 정리
2026년 11월 30일
09시 산책
'''),
    );
    expect(
      completedTimeChecklist(events, DateTime(2026, 11, 30, 0, 30)).single.body,
      '22시~23시 정리',
    );
    expect(completedTimeChecklist(events, DateTime(2026, 11, 30, 8)), isEmpty);
  });
}

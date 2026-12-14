import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tta_scheduler/engine/focus_policy.dart';
import 'package:tta_scheduler/engine/schedule_events.dart';
import 'package:tta_scheduler/engine/schedule_parser.dart';

List<ScheduleEvent> parse(String text) =>
    buildScheduleEvents(ScheduleParser.parse(text));

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'tta_blocked_sites': <String>['video.example'],
    });
  });

  test(
    'overnight uses the actual end and the briefing, not editor handoff',
    () {
      final events = parse('''
2026년 11월 29일
22시 정리
23시~01시 마무리
2026년 11월 30일
09시~10시 산책
''');
      final heading = DateTime(2026, 11, 29);
      DateTime at(int hour, [int minute = 0]) =>
          DateTime(2026, 11, 30, hour, minute);
      final morning = retainedScheduleEvents(events, at(8)).toList();
      expect(focusGate(events, at(0, 59)).locked, isNull);
      expect(focusGate(events, at(1)).locked, heading);
      expect(completedTimeChecklist(morning, at(8)), isEmpty);
      expect(focusGate(morning, at(8, 29)).locked, heading);
      expect(focusGate(morning, at(8, 30)).released, isTrue);
      expect(focusGate(morning, at(9)).locked, isNull);
      expect(focusGate(morning, at(10)).locked, at(0));
    },
  );

  test('a missing or memo-only section cannot expire a saved lock', () async {
    final prefs = await SharedPreferences.getInstance();
    final planned = parse('2026년 11월 23일\n18시~19시 식사');
    expect(
      (await FocusPolicy(
        prefs,
      ).gate(planned, DateTime(2026, 11, 23, 19))).locked,
      DateTime(2026, 11, 23),
    );
    await prefs.reload();
    final restart = FocusPolicy(prefs);
    final now = DateTime(2026, 11, 27, 8, 40);
    expect((await restart.gate([], now)).locked, isNotNull);
    expect(
      (await restart.gate(parse('2026년 11월 27일\n[메모]\n휴식'), now)).locked,
      isNotNull,
    );
    final copy = parse('2026년 11월 27일\n09시~10시 산책');
    final within = await restart.gate(copy, now);
    expect(within.locked, isNull);
    expect(within.released, isTrue);
    expect((await restart.gate([], now)).locked, isNotNull);
    expect(
      (await restart.gate(copy, DateTime(2026, 11, 27, 9))).locked,
      isNull,
    );
    expect((await restart.gate([], DateTime(2026, 11, 27, 9))).locked, isNull);
  });

  test(
    'gaps, overlapping blocks and a standalone start respect the final boundary',
    () {
      final overlaps = parse('2026년 11월 23일\n09시~13시 독서\n10시~11시 운동');
      final starts = overlaps.where((e) => e.title == scheduleStartTitle);
      expect(starts.first.checkAt, DateTime(2026, 11, 23, 10));
      expect(
        starts.first.toJson()['sectionEnd'],
        DateTime(2026, 11, 23, 13).millisecondsSinceEpoch,
      );
      expect(focusGate(overlaps, DateTime(2026, 11, 23, 12)).locked, isNull);
      expect(focusGate(overlaps, DateTime(2026, 11, 23, 13)).locked, isNotNull);
      final single = parse('2026년 11월 23일\n17시 귀가\n2026년 11월 27일\n09시~10시 산책');
      expect(focusGate(single, DateTime(2026, 11, 23, 17)).locked, isNotNull);
      expect(
        focusGate(single, DateTime(2026, 11, 27, 8, 29)).locked,
        isNotNull,
      );
      expect(focusGate(single, DateTime(2026, 11, 27, 8, 30)).released, isTrue);
    },
  );

  test(
    'repeated edits, sync, restart and digest preserve the active snapshot',
    () async {
      final prefs = await SharedPreferences.getInstance();
      var policy = FocusPolicy(prefs);
      final events = parse(
        '2026년 11월 29일\n09시~10시 공부\n2026년 11월 30일\n09시~10시 산책',
      );
      final edit = DateTime(2026, 11, 29, 9);
      await policy.select([], events, edit);
      expect(policy.selected, isEmpty);
      expect(await policy.effective(events, edit), ['video.example']);
      await policy.select(['game.example'], events, DateTime(2026, 11, 29, 10));
      await prefs.reload();
      policy = FocusPolicy(prefs);
      final revised = parse(
        '2026년 11월 29일\n09시~10시 수정한 공부\n2026년 11월 30일\n09시~10시 산책',
      );
      expect(policy.selected, ['game.example']);
      expect(await policy.effective(revised, DateTime(2026, 11, 30, 8, 30)), [
        'video.example',
      ]);
      expect(await policy.effective(revised, DateTime(2026, 11, 30, 9)), [
        'game.example',
      ]);
      expect(await policy.effective([], DateTime(2026, 11, 30, 10)), [
        'game.example',
      ]);
    },
  );

  test('only an end review, including a shared end/start, enables editing', () {
    final events = parse('2026년 11월 29일\n09시~10시 공부\n10시~11시 운동\n12시~13시 산책');
    final starts = events.where((e) => e.title == scheduleStartTitle).toList();
    expect(isPlanReview(events, events.firstWhere((e) => e.isDigest)), isFalse);
    expect(isPlanReview(events, starts.first), isFalse);
    expect(isPlanReview(events, starts[1]), isTrue);
    expect(isPlanReview(events, starts.last), isFalse);
    expect(isPlanReview(events, events.last), isTrue);
  });
}

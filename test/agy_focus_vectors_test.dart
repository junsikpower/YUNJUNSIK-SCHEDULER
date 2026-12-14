import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tta_scheduler/engine/focus_policy.dart';
import 'package:tta_scheduler/engine/schedule_events.dart';
import 'package:tta_scheduler/engine/schedule_parser.dart';

// Synthetic external QA vectors; real account, schedule and source stayed local.
List<ScheduleEvent> events(String text) => buildScheduleEvents(
  ScheduleParser.parse(text, referenceDate: DateTime(2031, 1, 1)),
);
DateTime at(int m, int d, int h, [int min = 0]) => DateTime(2031, m, d, h, min);

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({
      'tta_blocked_sites': <String>['a.example'],
    }),
  );

  test(
    'external V1: an edit waits through an ending and same-day gap',
    () async {
      final e = events('2031년 1월 6일\n09시~10시 A\n14시~15시 B');
      final p = FocusPolicy(await SharedPreferences.getInstance());
      await p.select(['b.example'], e, at(1, 6, 9, 30));
      expect(await p.effective(e, at(1, 6, 10)), ['a.example']);
      expect(await p.effective(e, at(1, 6, 13, 59)), ['a.example']);
      expect(await p.effective(e, at(1, 6, 14)), ['b.example']);
    },
  );

  test(
    'external V2: final scheduled end starts the independent night gate',
    () {
      final e = events('2031년 2월 10일\n16시~17시 A\n2031년 2월 11일\n09시~10시 B');
      expect(focusGate(e, at(2, 10, 16, 59)).locked, isNull);
      expect(focusGate(e, at(2, 10, 17)).locked, at(2, 10, 0));
      expect(focusGate(e, at(2, 10, 23, 59)).locked, at(2, 10, 0));
      expect(focusGate(e, at(2, 11, 8, 29)).locked, at(2, 10, 0));
      expect(focusGate(e, at(2, 11, 8, 30)).released, isTrue);
    },
  );

  test(
    'external V3: a persisted lock survives a blank restart and future date gap',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final a = events('2031년 3월 10일\n18시~19시 A');
      expect(
        (await FocusPolicy(prefs).gate(a, at(3, 10, 19))).locked,
        isNotNull,
      );
      await prefs.reload();
      final p = FocusPolicy(prefs);
      expect((await p.gate([], at(3, 11, 0, 15))).locked, isNotNull);
      final b = events('2031년 3월 12일\n09시~10시 B');
      expect((await p.gate(b, at(3, 11, 8))).locked, isNotNull);
      expect((await p.gate(b, at(3, 12, 8, 29))).locked, isNotNull);
      expect((await p.gate(b, at(3, 12, 8, 30))).released, isTrue);
    },
  );

  test('external V4: arriving copied task provides the digest boundary', () {
    final first = events('2031년 4월 14일\n17시~18시 A');
    final locked = focusGate(first, at(4, 14, 18)).locked;
    final copied = events('2031년 4월 15일\n08시~09시 B');
    expect(
      focusGate(copied, at(4, 15, 7, 29), previous: locked).locked,
      isNotNull,
    );
    expect(
      focusGate(copied, at(4, 15, 7, 30), previous: locked).released,
      isTrue,
    );
  });

  test(
    'external V5: overnight config stays frozen until automatic start time',
    () async {
      final e = events('2031년 5월 5일\n18시~19시 A\n2031년 5월 6일\n09시~10시 B');
      final p = FocusPolicy(await SharedPreferences.getInstance());
      await p.select(['b.example'], e, at(5, 5, 22, 30));
      expect(await p.effective(e, at(5, 6, 8, 29)), ['a.example']);
      expect((await p.gate(e, at(5, 6, 8, 30))).released, isTrue);
      expect(await p.effective(e, at(5, 6, 8, 30)), ['a.example']);
      expect(await p.effective(e, at(5, 6, 9)), ['b.example']);
    },
  );

  test(
    'external V6: simultaneous start/end allows a separate review section',
    () async {
      final e = events('2031년 6월 12일\n09시~10시 A\n10시~11시 B');
      final p = FocusPolicy(await SharedPreferences.getInstance());
      await p.select(['b.example'], e, at(6, 12, 9, 45));
      final start = e.singleWhere(
        (x) => x.title == scheduleStartTitle && x.time == at(6, 12, 10),
      );
      expect(isPlanReview(e, start), isTrue);
      expect(focusGate(e, at(6, 12, 10)).locked, isNull);
      expect(await p.effective(e, at(6, 12, 10)), ['b.example']);
      expect(focusGate(e, at(6, 12, 11)).locked, isNotNull);
    },
  );

  test(
    'external V7: the next midnight plan can start its digest at final end',
    () {
      final e = events(
        '2031년 7월 20일\n22시30분~23시30분 A\n2031년 7월 21일\n00시~01시 B',
      );
      expect(focusGate(e, at(7, 20, 23, 29)).locked, isNull);
      expect(focusGate(e, at(7, 20, 23, 30)).released, isTrue);
      expect(focusGate(e, at(7, 20, 23, 45)).released, isTrue);
    },
  );

  test(
    'external V8: a late sync of the old task does not drop a night lock',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final p = FocusPolicy(prefs);
      final a = events('2031년 8월 18일\n17시~18시 A');
      expect((await p.gate(a, at(8, 18, 18))).locked, at(8, 18, 0));
      expect((await p.gate([], at(8, 18, 21))).locked, at(8, 18, 0));
      expect((await p.gate(a, at(8, 18, 21, 15))).locked, at(8, 18, 0));
      expect((await p.gate(a, at(8, 19, 0, 5))).locked, at(8, 18, 0));
    },
  );
}

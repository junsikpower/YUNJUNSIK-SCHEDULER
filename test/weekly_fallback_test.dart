import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/engine/schedule_parser.dart';
import 'package:tta_scheduler/engine/weekly_fallback.dart';

void main() {
  const archive = {
    'title': '보관 기록',
    'content':
        '2026년 11월 21일 계획\n08시~09시 산책\n공원 한 바퀴\n'
        '```\n2026년 11월 22일\n메모 원문\n```',
  };

  test('copies the target weekday after the last overnight alarm', () {
    const text =
        '2026년 11월 27일 계획\r\n23시~01시 정리\r\n\r\n'
        '2026년 11월 28일 계획  \r\n\r\n2026년 11월 29일 계획\r\n09시 공부';
    final copy = WeeklyFallback.next(text, [
      archive,
    ], DateTime(2026, 11, 27, 22))!;
    expect(copy.target, DateTime(2026, 11, 28));
    expect(copy.deadline, DateTime(2026, 11, 28, 1));
    expect(
      copy.text,
      '2026년 11월 27일 계획\r\n23시~01시 정리\r\n\r\n'
      '2026년 11월 28일 계획  \r\n08시~09시 산책\r\n공원 한 바퀴\r\n'
      '```\r\n2026년 11월 22일\r\n메모 원문\r\n```\r\n\r\n'
      '2026년 11월 29일 계획\r\n09시 공부',
    );
    expect(
      ScheduleParser.parse(copy.text)[1].blocks.single.rawText,
      '08시~09시 산책\r\n공원 한 바퀴\r',
    );
    expect(
      WeeklyFallback.next(copy.text, [archive], DateTime(2026, 11, 28, 8)),
      isNull,
    );
  });

  test('preserves manual text and skips a missing weekly source', () {
    const today = '2026년 11월 27일\n18시~19시 공부';
    expect(WeeklyFallback.next(today, [], DateTime(2026, 11, 27, 18)), isNull);
    const written = '$today\n\n2026년 11월 28일\n오후에 약속 잡기';
    final now = DateTime(2026, 11, 27, 19);
    expect(WeeklyFallback.next(written, [archive], now), isNull);
    expect(
      WeeklyFallback.containsPlan(written, DateTime(2026, 11, 28), now),
      isTrue,
    );
    expect(
      WeeklyFallback.next(today, [archive], DateTime(2026, 11, 29)),
      isNull,
    );
  });
}

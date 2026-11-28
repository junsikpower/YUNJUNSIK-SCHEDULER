import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/engine/schedule_parser.dart';

void main() {
  group('explicit date headings', () {
    for (final line in [
      '내일',
      '내일 할 일',
      '09시 내일 할 일',
      '12시30분~01시30분 3d프린터 공부',
      '10월 30일 자료 읽기',
      '2026년 2월 30일',
    ]) {
      test(
        'body stays body: $line',
        () => expect(ScheduleParser.isDateLine(line), isFalse),
      );
    }
    for (final line in [
      '2026년 10월 30일 계획',
      '26년 10월 30일',
      '10월 30일 (금)',
      '2026-10-30',
      '2026.10.30',
      '10/30',
    ]) {
      test(
        'date: $line',
        () => expect(ScheduleParser.isDateLine(line), isTrue),
      );
    }
  });
  test('3d title does not consume minutes or suppress following date', () {
    final plans = ScheduleParser.parse(
      '2026년 10월 30일\n12시30분~01시30분 3d프린터 공부\n2026년 10월 31일\n09시 3d프린터 공부',
    );
    expect(plans, hasLength(2));
    final first = plans.first.blocks.single;
    expect(first.startTime!.hour, 12);
    expect(first.startTime!.minute, 30);
    expect(first.endTime!.hour, 25);
    expect(first.endTime!.minute, 30);
    expect(plans.last.blocks.single.startTime!.minute, 0);
    expect(plans.last.blocks.single.rawText, contains('3d프린터'));
  });
  test('23 to 12 means next midnight', () {
    final plan = ScheduleParser.parse('2026년 10월 30일\n23시~12시 휴식').single;
    final block = plan.blocks.single;
    expect(block.endTime!.hour, 24);
    expect(
      ScheduleParser.getOvernightEndTime(block, plan.parsedDate),
      DateTime(2026, 10, 31),
    );
  });
  test('12 after a night start is next midnight', () {
    final blocks = ScheduleParser.parse(
      '2026년 10월 30일\n23시 휴식\n12시30분 취침',
    ).single.blocks;
    expect(blocks.last.startTime!.hour, 24);
    expect(blocks.last.startTime!.minute, 30);
  });
  test('explicit noon and midnight take precedence', () {
    final blocks = ScheduleParser.parse(
      '2026년 10월 30일\n오전 12시 시작\n오후 12시 식사',
    ).single.blocks;
    expect(blocks.first.startTime!.hour, 0);
    expect(blocks.last.startTime!.hour, 12);
  });
  test('24 hour retains next-day offset', () {
    final block = ScheduleParser.parse(
      '2026년 10월 30일\n24시20분 취침',
    ).single.blocks.single;
    expect(block.startTime!.hour, 24);
    expect(block.startTime!.minute, 20);
  });
  test('overlap stays on the same day', () {
    final blocks = ScheduleParser.parse(
      '2026년 10월 30일\n09시~11시 공부\n10시~12시 회의',
    ).single.blocks;
    expect(blocks.last.startTime!.hour, 10);
  });
  test('memo grammar and date association stay intact', () {
    final plans = ScheduleParser.parse(
      '2026년 10월 30일\n09시 공부\n```내일 3d 자료\n23시 메모```\n2026년 10월 31일\n10시 운동',
    );
    expect(plans.first.blocks, hasLength(1));
    expect(plans.first.memos.single, contains('내일 3d'));
    expect(plans.last.parsedDate, DateTime(2026, 10, 31));
  });
  test('year rollover follows December', () {
    final plans = ScheduleParser.parse('2026년 12월 31일\n23시 공부\n1월 1일\n09시 운동');
    expect(plans.last.parsedDate, DateTime(2027, 1, 1));
  });
  test('invalid minutes do not make a clock block', () {
    expect(ScheduleParser.parse('2026년 10월 30일\n09시75분 오류'), isEmpty);
  });
}

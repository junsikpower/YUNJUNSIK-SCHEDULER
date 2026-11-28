// 스케줄 파싱 엔진
// - 사용자가 쓴 줄글에서 시간, 날짜, 메모를 추출
// - 다음날 시간은 24 이상인 시각으로 보존

/// ─── 시간 정보를 담는 데이터 구조 ───────────────────────────────
class ParsedTime {
  final int hour; // 기준 날짜로부터의 시각. 24 이상이면 다음날
  final int minute; // 분 (0~59)

  const ParsedTime({required this.hour, required this.minute});

  @override
  String toString() =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

/// ─── 하나의 '할 일 덩어리' 데이터 구조 ────────────────────────────
class ScheduleBlock {
  final ParsedTime? startTime; // 시작 시간 (없을 수도 있음)
  final ParsedTime? endTime; // 종료 시간 (없을 수도 있음)
  final String rawText; // 원본 줄 텍스트
  final bool isOvernight; // 자정을 넘기는 일정 여부

  const ScheduleBlock({
    this.startTime,
    this.endTime,
    required this.rawText,
    this.isOvernight = false,
  });
}

/// ─── 날짜별로 묶인 하루 계획 데이터 구조 ──────────────────────────
class DayPlan {
  final String dateLabel; // "2026년 4월 9일" 같은 날짜 원문 텍스트
  final DateTime parsedDate; // 연도 보정 및 생략이 완벽히 계산된 실제 날짜
  final List<ScheduleBlock> blocks; // 그 날의 일정 덩어리들
  final List<String> memos; // ``` 안에 있던 메모들

  const DayPlan({
    required this.dateLabel,
    required this.parsedDate,
    required this.blocks,
    required this.memos,
  });
}

/// ─── 핵심 파싱 클래스 ──────────────────────────────────────────
class ScheduleParser {
  // ─── 시간 정규식 패턴들 (다양한 표현 방식 모두 인식) ────────────
  // 인식 가능한 형식들:
  //   "09시", "9시", "09:30", "9:30", "10시 30분", "오전 9시", "오후 3시 30분"
  //   "23시~01시", "10시30분~12시30분" (범위)
  // Only the leading clock expression belongs to the schedule grammar.
  // In particular, the 3 in "09시 3d프린터" belongs to the title.
  static final RegExp _timePattern = RegExp(
    r'^\s*(오전|오후)?\s*(\d{1,2})(?:시(?!간)(?:\s*(\d{1,2})분)?|:(\d{2})(?:분)?)',
  );
  static final RegExp _dateLine = RegExp(
    r'^\s*(?:(\d{2,4})\s*년\s*)?(\d{1,2})\s*월\s*(\d{1,2})\s*일'
    r'(?:\s*\([월화수목금토일](?:요일)?\))?(?:\s*계획)?\s*$',
  );
  static final RegExp _numericDateLine = RegExp(
    r'^\s*(?:(\d{2,4})[./-])?(\d{1,2})[./-](\d{1,2})\.?'
    r'(?:\s*\([월화수목금토일](?:요일)?\))?(?:\s*계획)?\s*$',
  );

  static bool isDateLine(String line) => _dateMatch(line) != null;

  static RegExpMatch? _dateMatch(String line) {
    final match =
        _dateLine.firstMatch(line) ?? _numericDateLine.firstMatch(line);
    if (match == null) return null;
    final year = int.tryParse(match.group(1) ?? '') ?? 2000;
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final date = DateTime(year < 100 ? year + 2000 : year, month, day);
    return date.month == month && date.day == day ? match : null;
  }

  // ─── 메인 파싱 함수: 전체 텍스트 → 날짜별 계획 목록 ─────────────
  static List<DayPlan> parse(String fullText, {DateTime? referenceDate}) {
    if (fullText.trim().isEmpty) return [];

    final List<DayPlan> result = [];
    String currentDateLabel = '';

    // 전체 텍스트를 메모 블록과 스케줄 블록으로 구분
    final chunks = fullText.split('```');

    List<ScheduleBlock> currentBlocks = [];
    List<String> currentMemos = [];
    DateTime lastResolvedDate = referenceDate ?? DateTime.now();

    void saveCurrentDay() {
      if (currentBlocks.isNotEmpty || currentMemos.isNotEmpty) {
        final labelToParse = currentDateLabel.isEmpty ? '오늘' : currentDateLabel;
        final resolvedDate = resolvePlanDate(labelToParse, lastResolvedDate);
        lastResolvedDate = resolvedDate; // 다음 일정을 위해 현재 날짜를 저장

        result.add(
          DayPlan(
            dateLabel: labelToParse,
            parsedDate: resolvedDate,
            blocks: currentBlocks,
            memos: currentMemos,
          ),
        );
      }
    }

    for (int i = 0; i < chunks.length; i++) {
      final chunk = chunks[i];
      final isMemoBlock = (i % 2 != 0);

      if (isMemoBlock) {
        // 💡 1. 백틱(```) 안쪽이면 무조건 메모로 저장!
        if (chunk.trim().isNotEmpty) {
          currentMemos.add(chunk.trim());
        }
      } else {
        // 💡 2. 일반 텍스트 영역이면 날짜/시간 스케줄 스캔
        final lines = chunk.split('\n');
        for (final line in lines) {
          if (isDateLine(line)) {
            // 날짜가 나오면 이전 날짜까지 모아둔 일정+메모를 정산
            saveCurrentDay();
            currentDateLabel = line.trim();
            currentBlocks = [];
            currentMemos = []; // 날짜가 바뀌었으므로 새 메모통 준비
          } else if (_hasTime(line)) {
            final parsed = _parseScheduleBlock(line);
            final prev = currentBlocks.isNotEmpty ? currentBlocks.last : null;
            currentBlocks.add(_normalizeBlockBySequence(parsed, prev));
          } else if (line.trim().isNotEmpty && currentBlocks.isNotEmpty) {
            // 시간이 명시되지 않은 줄은 직전 시간표에 설명으로 들러붙음
            final last = currentBlocks.last;
            currentBlocks[currentBlocks.length - 1] = ScheduleBlock(
              startTime: last.startTime,
              endTime: last.endTime,
              rawText: '${last.rawText}\n$line',
              isOvernight: last.isOvernight,
            );
          }
        }
      }
    }

    // 마지막 남은 자투리 데이터 모아서 저장
    saveCurrentDay();

    return result;
  }

  // ─── 한 줄에서 시작/종료 시간 파싱 ──────────────────────────
  static ScheduleBlock _parseScheduleBlock(String line) {
    // "~" 기호를 기준으로 시작~종료 분리
    final parts = line.split(RegExp(r'[~\-–]'));

    ParsedTime? startTime;
    ParsedTime? endTime;

    if (parts.isNotEmpty) {
      startTime = _extractFirstTime(parts[0]);
    }
    if (parts.length > 1) {
      endTime = _extractFirstTime(parts[1]);
    }

    // In the user's night-time notation, 23시~12시 ends at midnight.
    if (startTime != null &&
        startTime.hour >= 18 &&
        endTime?.hour == 12 &&
        !parts[1].contains('오후')) {
      endTime = ParsedTime(hour: 0, minute: endTime!.minute);
    }
    final isOvernight =
        startTime != null &&
        endTime != null &&
        (endTime.hour * 60 + endTime.minute) <
            (startTime.hour * 60 + startTime.minute);

    return ScheduleBlock(
      startTime: startTime,
      endTime: endTime,
      rawText: line,
      isOvernight: isOvernight,
    );
  }

  // 같은 날짜 섹션 안에서는 아래로 갈수록 시간이 늦어진다고 가정해
  // 시간이 역전되면 +24시간을 누적 적용합니다.
  static ScheduleBlock _normalizeBlockBySequence(
    ScheduleBlock block,
    ScheduleBlock? previous,
  ) {
    int? start = _toAbsMinutes(block.startTime);
    int? end = _toAbsMinutes(block.endTime);

    final prevAnchor = _toAbsMinutes(previous?.startTime ?? previous?.endTime);
    if (prevAnchor != null &&
        prevAnchor % 1440 >= 18 * 60 &&
        start != null &&
        start ~/ 60 == 12 &&
        !block.rawText.trimLeft().startsWith('오후')) {
      start -= 12 * 60;
      if (end != null && end ~/ 60 == 12) end -= 12 * 60;
    }
    final currAnchor = start ?? end;
    int shift = 0;

    if (prevAnchor != null && currAnchor != null) {
      while (currAnchor + shift < prevAnchor) {
        shift += 24 * 60;
      }
    }

    if (start != null) start += shift;
    if (end != null) end += shift;

    bool isOvernight = block.isOvernight;
    if (start != null && end != null && end < start) {
      end += 24 * 60;
      isOvernight = true;
    }

    return ScheduleBlock(
      startTime: _fromAbsMinutes(start),
      endTime: _fromAbsMinutes(end),
      rawText: block.rawText,
      isOvernight: isOvernight,
    );
  }

  static int? _toAbsMinutes(ParsedTime? t) {
    if (t == null) return null;
    return t.hour * 60 + t.minute;
  }

  static ParsedTime? _fromAbsMinutes(int? totalMinutes) {
    if (totalMinutes == null) return null;
    final hour = totalMinutes ~/ 60;
    final minute = totalMinutes % 60;
    return ParsedTime(hour: hour, minute: minute);
  }

  // ─── 문자열에서 첫 번째 시간 추출 ───────────────────────────
  static ParsedTime? _extractFirstTime(String text) {
    final match = _timePattern.firstMatch(text);
    if (match == null) return null;

    int hour = int.parse(match.group(2)!);
    final minute = int.tryParse(match.group(3) ?? match.group(4) ?? '0') ?? 0;
    final meridiem = match.group(1);
    if (hour > 24 || minute > 59) return null;
    if (meridiem != null) {
      if (hour < 1 || hour > 12) return null;
      hour = hour % 12 + (meridiem == '오후' ? 12 : 0);
    }
    return ParsedTime(hour: hour, minute: minute);
  }

  static bool _hasTime(String line) => _extractFirstTime(line) != null;

  /// 현재 시각 기준으로 활성 날짜 섹션을 선택
  /// 규칙: 다음 날짜의 첫 일정 시작 1시간 전(혹은 이전 날짜 마지막 알림 1분 후)부터 다음 날짜로 전환
  static DayPlan? pickActivePlan(List<DayPlan> dayPlans, {DateTime? now}) {
    if (dayPlans.isEmpty) return null;

    final nowTime = now ?? DateTime.now();
    DayPlan active = dayPlans.first;

    for (int i = 1; i < dayPlans.length; i++) {
      final nextPlan = dayPlans[i];
      final prevPlan = dayPlans[i - 1];
      final switchTime = _resolveSwitchTime(nextPlan, prevPlan);

      if (nowTime.isBefore(switchTime)) {
        break;
      }
      active = nextPlan;
    }

    return active;
  }

  static DateTime _resolveSwitchTime(DayPlan plan, DayPlan? prevPlan) {
    final firstStart = _resolveFirstStartTime(plan);
    DateTime switchTime;
    if (firstStart != null) {
      switchTime = firstStart.subtract(const Duration(hours: 1));
    } else {
      switchTime = DateTime(
        plan.parsedDate.year,
        plan.parsedDate.month,
        plan.parsedDate.day,
      );
    }

    if (prevPlan != null) {
      final lastAlarm = _resolveLastAlarmTime(prevPlan);
      if (lastAlarm != null && switchTime.isBefore(lastAlarm)) {
        switchTime = lastAlarm.add(const Duration(minutes: 1));
      }
    }

    return switchTime;
  }

  static DateTime? _resolveLastAlarmTime(DayPlan plan) {
    DateTime? last;
    final baseDate = plan.parsedDate;

    for (final block in plan.blocks) {
      if (block.startTime != null) {
        final start = DateTime(
          baseDate.year,
          baseDate.month,
          baseDate.day,
          block.startTime!.hour,
          block.startTime!.minute,
        );
        if (last == null || start.isAfter(last)) {
          last = start;
        }
      }
      if (block.endTime != null) {
        DateTime? end;
        if (block.isOvernight) {
          end = getOvernightEndTime(block, baseDate);
        } else {
          end = DateTime(
            baseDate.year,
            baseDate.month,
            baseDate.day,
            block.endTime!.hour,
            block.endTime!.minute,
          );
        }
        if (end != null && (last == null || end.isAfter(last))) {
          last = end;
        }
      }
    }
    return last;
  }

  static DateTime? _resolveFirstStartTime(DayPlan plan) {
    DateTime? first;

    for (final block in plan.blocks) {
      if (block.startTime == null) continue;
      final candidate = DateTime(
        plan.parsedDate.year,
        plan.parsedDate.month,
        plan.parsedDate.day,
        block.startTime!.hour,
        block.startTime!.minute,
      );
      if (first == null || candidate.isBefore(first)) {
        first = candidate;
      }
    }

    return first;
  }

  /// dateLabel 문자열을 실제 날짜로 변환
  /// 예) "2026년 4월 12일 계획", "4월 12일", "26년 5월 11일"
  static DateTime resolvePlanDate(String dateLabel, DateTime fallback) {
    final m = _dateMatch(dateLabel);
    if (m == null) {
      return DateTime(fallback.year, fallback.month, fallback.day);
    }

    final parsedMonth = int.tryParse(m.group(2) ?? '') ?? fallback.month;
    final parsedDay = int.tryParse(m.group(3) ?? '') ?? fallback.day;

    int year = fallback.year;
    if (m.group(1) != null) {
      year = int.parse(m.group(1)!);
      if (year < 100) {
        year += 2000; // 2자리 연도 보정 (26 -> 2026)
      }
    } else {
      // 연도를 아예 안 적었을 때는 '전날(fallback)의 다음 날' 연도를 따름
      year = fallback.year + (parsedMonth == 1 && fallback.month == 12 ? 1 : 0);
    }

    return DateTime(year, parsedMonth, parsedDay);
  }

  /// 오버나이트 블록이 끝나는 실제 DateTime 반환
  /// (다이제스트 알람 타이밍 계산에 사용)
  static DateTime? getOvernightEndTime(
    ScheduleBlock block,
    DateTime baseDate, // 기준 날짜 (일정이 속한 날)
  ) {
    if (!block.isOvernight || block.endTime == null) return null;

    final endHour = block.endTime!.hour; // 이미 +24 된 상태
    final actualHour = endHour - 24; // 실제 표시 시간 (예: 1시)

    // 다음 날 새벽으로 DateTime 생성
    return DateTime(
      baseDate.year,
      baseDate.month,
      baseDate.day + 1, // 하루 뒤
      actualHour,
      block.endTime!.minute,
    );
  }
}

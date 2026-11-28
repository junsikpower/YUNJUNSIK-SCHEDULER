import 'schedule_parser.dart';

/// A copy from the target date's weekday in the preceding week.
class WeeklyFallback {
  final DateTime target;
  final DateTime deadline;
  final String text;

  const WeeklyFallback(this.target, this.deadline, this.text);

  static WeeklyFallback? next(
    String text,
    List<Map<String, String>> archives,
    DateTime now,
  ) {
    final today = DateTime(now.year, now.month, now.day);
    final active = _sections(text, today);
    final sections = [
      ...active,
      for (final archive in archives)
        ..._sections(archive['content'] ?? '', today, includeUndated: false),
    ];
    final timed = <DateTime, List<_Section>>{};
    final written = <DateTime>{};
    for (final section in sections) {
      if (section.body.trim().isNotEmpty) written.add(section.date);
      if (section.lastAlarm != null) {
        (timed[section.date] ??= []).add(section);
      }
    }
    final candidates = timed.keys.toList()..sort();
    WeeklyFallback? earliest;
    for (final previous in candidates) {
      final target = _shift(previous, 1);
      if (target.isBefore(today) || written.contains(target)) continue;
      final source = timed[_shift(target, -7)]
          ?.where((section) => section.complete)
          .firstOrNull;
      if (source == null) continue;
      final deadline = timed[previous]!
          .map((section) => section.lastAlarm!)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      if (!deadline.isBefore(_shift(target, 1)) ||
          (earliest != null && !deadline.isBefore(earliest.deadline))) {
        continue;
      }

      final placeholder = active
          .where((s) => s.date == target && s.bodyStart > s.start)
          .firstOrNull;
      final eol = text.contains('\r\n') ? '\r\n' : '\n';
      final body = source.body.trimRight().replaceAll(RegExp(r'\r?\n'), eol);
      final String updated;
      if (placeholder != null) {
        final header = text.substring(0, placeholder.bodyStart);
        final separator = header.endsWith('\n') ? '' : eol;
        updated =
            '$header$separator$body$eol$eol${text.substring(placeholder.end)}';
      } else {
        if (active.isNotEmpty && !active.last.complete) continue;
        final title = '${target.year}년 ${target.month}월 ${target.day}일 계획';
        final following = active
            .where((s) => s.date.isAfter(target) && s.bodyStart > s.start)
            .firstOrNull;
        final offset = following?.start ?? text.length;
        final before = text.substring(0, offset);
        final separator = before.isEmpty || before.endsWith('$eol$eol')
            ? ''
            : before.endsWith(eol)
            ? eol
            : '$eol$eol';
        updated =
            '$before$separator$title$eol$body$eol$eol${text.substring(offset)}';
      }
      earliest = WeeklyFallback(target, deadline, updated);
    }
    return earliest;
  }

  static bool containsPlan(String text, DateTime target, DateTime now) =>
      _sections(
        text,
        DateTime(now.year, now.month, now.day),
      ).any((s) => s.date == target && s.body.trim().isNotEmpty);

  static DateTime _shift(DateTime date, int days) =>
      DateTime(date.year, date.month, date.day + days);

  static List<_Section> _sections(
    String text,
    DateTime reference, {
    bool includeUndated = true,
  }) {
    final result = <_Section>[];
    var date = reference;
    var start = 0;
    var bodyStart = 0;
    var inMemo = false;
    var dated = false;

    void addSection(int end) {
      if (!dated && (!includeUndated || end == 0)) return;
      final body = text.substring(bodyStart, end);
      DateTime? last;
      for (final day in ScheduleParser.parse(body, referenceDate: date)) {
        for (final block in day.blocks) {
          final time = block.endTime ?? block.startTime;
          if (time == null) continue;
          final at = DateTime(
            date.year,
            date.month,
            date.day,
            time.hour,
            time.minute,
          );
          if (last == null || at.isAfter(last)) last = at;
        }
      }
      result.add(_Section(date, start, bodyStart, end, body, last, !inMemo));
    }

    for (final line in RegExp(r'[^\n]*\n|[^\n]+$').allMatches(text)) {
      final value = line.group(0)!;
      if (!inMemo && ScheduleParser.isDateLine(value.trimRight())) {
        addSection(line.start);
        date = ScheduleParser.resolvePlanDate(value, date);
        start = line.start;
        bodyStart = line.end;
        dated = true;
      }
      if ('```'.allMatches(value).length.isOdd) inMemo = !inMemo;
    }
    addSection(text.length);
    return result;
  }
}

class _Section {
  final DateTime date;
  final int start, bodyStart, end;
  final String body;
  final DateTime? lastAlarm;
  final bool complete;

  const _Section(
    this.date,
    this.start,
    this.bodyStart,
    this.end,
    this.body,
    this.lastAlarm,
    this.complete,
  );
}

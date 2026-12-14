import 'dart:convert';
import 'schedule_parser.dart';

const scheduleStartTitle = '지금 할 계획';

class ScheduleEvent {
  final int id;
  final DateTime time;
  final String title;
  final String body;
  final String dateLabel;
  final String sourceText;
  final bool isDigest;
  final DateTime? planStart;
  final DateTime? checkAt;
  final DateTime? sectionDate;
  final DateTime? sectionUntil;
  // Actual end of the last plan, even when checkAt is shortened by overlap.
  final DateTime? sectionEnd;
  const ScheduleEvent({
    required this.id,
    required this.time,
    required this.title,
    required this.body,
    required this.dateLabel,
    required this.sourceText,
    this.isDigest = false,
    this.planStart,
    this.checkAt,
    this.sectionDate,
    this.sectionUntil,
    this.sectionEnd,
  });

  DateTime get checklistDate => sectionDate ?? time;

  bool isChecklistItemOn(DateTime day) =>
      title == scheduleStartTitle && sameScheduleDay(checklistDate, day);

  Map<String, dynamic> toJson() => {
    'id': id,
    'time': time.millisecondsSinceEpoch,
    'title': title,
    'body': body,
    'dateLabel': dateLabel,
    'sourceText': sourceText,
    'isDigest': isDigest,
    if (planStart != null) 'planStart': planStart!.millisecondsSinceEpoch,
    if (checkAt != null) 'checkAt': checkAt!.millisecondsSinceEpoch,
    if (sectionDate != null)
      'sectionDay': sectionDate!.toIso8601String().split('T').first,
    if (sectionEnd != null) 'sectionEnd': sectionEnd!.millisecondsSinceEpoch,
    if (sectionUntil != null)
      'sectionUntil': sectionUntil!.millisecondsSinceEpoch,
  };
}

bool sameScheduleDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

DateTime checklistSection(List<ScheduleEvent> events, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  DateTime? overnight;
  for (final event in events) {
    final date = event.sectionDate;
    if (event.title == scheduleStartTitle &&
        date != null &&
        date.isBefore(today) &&
        event.sectionUntil?.isAfter(now) == true &&
        (overnight == null || date.isAfter(overnight))) {
      overnight = date;
    }
  }
  return overnight ?? today;
}

DateTime? latestStartedSection(Iterable<ScheduleEvent> events, DateTime now) {
  DateTime? latest;
  for (final event in events) {
    if (event.title != scheduleStartTitle || event.time.isAfter(now)) continue;
    final date = event.checklistDate;
    if (latest == null || date.isAfter(latest)) latest = date;
  }
  return latest == null
      ? null
      : DateTime(latest.year, latest.month, latest.day);
}

/// The next start can occupy the same alarm slot as an explicit or implicit
/// end. Only a genuine review boundary can expose editable completion rows.
bool isPlanReview(Iterable<ScheduleEvent> events, ScheduleEvent alarm) {
  if (alarm.isDigest) return false;
  return alarm.title == '계획 종료' ||
      events.any(
        (e) =>
            e.title == scheduleStartTitle &&
            (e.checkAt ?? e.time) == alarm.time &&
            (e.time.isBefore(alarm.time) || e.id == alarm.id),
      );
}

Iterable<ScheduleEvent> retainedScheduleEvents(
  List<ScheduleEvent> events,
  DateTime now,
) sync* {
  // Keep the latest started section until another starts. This also covers
  // multi-day gaps and the half-hour between editor handoff and briefing.
  // Past rows are only data for the blocker, never re-armed as alarms.
  final latest = latestStartedSection(events, now);
  for (final event in events) {
    if (event.time.isAfter(now) ||
        (latest != null && event.isChecklistItemOn(latest)) ||
        event.isChecklistItemOn(now) ||
        (event.title == scheduleStartTitle &&
            event.sectionUntil?.isAfter(now) == true)) {
      yield event;
    }
  }
}

List<ScheduleEvent> completedTimeChecklist(
  List<ScheduleEvent> events,
  DateTime now, {
  ScheduleEvent? before,
}) {
  final active = checklistSection(events, now);
  return [
    for (final event in events)
      if (event.isChecklistItemOn(active) &&
          !(event.checkAt ?? event.time).isAfter(now) &&
          (before == null ||
              event.time.isBefore(before.planStart ?? before.time)))
        event,
  ];
}

// IDs depend on event identity, never on which events have already elapsed.
int stableScheduleId(String value) {
  var hash = 2166136261;
  for (final byte in utf8.encode(value)) {
    hash = ((hash ^ byte) * 16777619) & 0x7fffffff;
  }
  return hash == 0 ? 1 : hash;
}

List<ScheduleEvent> buildScheduleEvents(List<DayPlan> plans) {
  final events = <ScheduleEvent>[];
  final seen = <String>{};
  final ids = <int>{};
  DateTime clock(DayPlan plan, ParsedTime t) {
    final date = plan.parsedDate;
    return DateTime(date.year, date.month, date.day, t.hour, t.minute);
  }

  final sectionStarts = <DateTime, Set<DateTime>>{};
  final sectionEnds = <DateTime, DateTime>{};
  for (final plan in plans) {
    final date = plan.parsedDate;
    final starts = sectionStarts.putIfAbsent(date, () => {});
    var last = sectionEnds[date];
    for (final block in plan.blocks) {
      final start = block.startTime;
      if (start != null) starts.add(clock(plan, start));
      final terminal = block.endTime ?? start;
      if (terminal == null) continue;
      final time = clock(plan, terminal);
      if (last == null || time.isAfter(last)) last = time;
    }
    if (last != null) sectionEnds[date] = last;
  }
  final followingStarts = {
    for (final entry in sectionStarts.entries)
      entry.key: _followingStarts(entry.value.toList()..sort()),
  };

  final sectionCutoffs = <DateTime, DateTime>{};
  for (final entry in sectionEnds.entries) {
    final date = entry.key;
    final last = entry.value;
    final midnight = DateTime(date.year, date.month, date.day + 1);
    final overnight = !last.isBefore(midnight);
    final nextDay = overnight
        ? DateTime(last.year, last.month, last.day)
        : midnight;
    final nextStarts = sectionStarts[nextDay];
    if (nextStarts == null && !overnight) continue;
    final nextSwitch = nextStarts == null
        ? DateTime(last.year, last.month, last.day + 1)
        : nextStarts.isEmpty
        ? nextDay
        : (nextStarts.toList()..sort()).first.subtract(
            const Duration(hours: 1),
          );
    // Match the editor's section handoff and allow time for the last alarm.
    final lastReview = last.add(const Duration(minutes: 1));
    final cutoff = nextSwitch.isAfter(lastReview) ? nextSwitch : lastReview;
    if (cutoff.isAfter(midnight)) sectionCutoffs[date] = cutoff;
  }

  void add(
    DateTime time,
    String kind,
    DayPlan plan,
    String body,
    String source, {
    DateTime? planStart,
    DateTime? checkAt,
  }) {
    final key = '${time.millisecondsSinceEpoch}|$kind|$body';
    if (!seen.add(key)) return;
    var id = stableScheduleId(key);
    while (!ids.add(id)) {
      id = (id + 1) & 0x7fffffff;
    }
    events.add(
      ScheduleEvent(
        id: id,
        time: time,
        title: kind == 'digest'
            ? '오늘 하루 브리핑'
            : kind == 'end'
            ? '계획 종료'
            : scheduleStartTitle,
        body: body,
        sourceText: source,
        dateLabel: plan.dateLabel,
        isDigest: kind == 'digest',
        planStart: planStart,
        checkAt: checkAt,
        sectionDate: plan.parsedDate,
        sectionUntil: sectionCutoffs[plan.parsedDate],
        sectionEnd: kind == 'start' ? sectionEnds[plan.parsedDate] : null,
      ),
    );
  }

  for (final plan in plans) {
    final starts =
        plan.blocks
            .where((b) => b.startTime != null)
            .map((b) => clock(plan, b.startTime!))
            .toList()
          ..sort();
    if (starts.isNotEmpty) {
      final body = [
        ...plan.blocks.map((b) => b.rawText),
        if (plan.memos.isNotEmpty) '[메모]',
        ...plan.memos,
      ].join('\n');
      add(
        starts.first.subtract(const Duration(minutes: 30)),
        'digest',
        plan,
        body.length > 1800 ? '${body.substring(0, 1800)}…' : body,
        '',
      );
    }
    for (final block in plan.blocks) {
      final label = block.rawText.split('\n').first.trim();
      final start = block.startTime == null
          ? null
          : clock(plan, block.startTime!);
      final end = block.endTime == null ? null : clock(plan, block.endTime!);
      if (start != null) {
        final next = followingStarts[plan.parsedDate]?[start];
        final due = next != null && (end == null || next.isBefore(end))
            ? next
            : end;
        add(
          start,
          'start',
          plan,
          label,
          block.rawText,
          planStart: start,
          checkAt: due ?? start,
        );
      }
      if (end != null) {
        add(end, 'end', plan, '$label 시간 종료', block.rawText, planStart: start);
      }
    }
  }
  events.sort((a, b) {
    final byTime = a.time.compareTo(b.time);
    if (byTime != 0) return byTime;
    final startPriority = (a.title == '지금 할 계획' ? 1 : 0).compareTo(
      b.title == '지금 할 계획' ? 1 : 0,
    );
    return startPriority != 0 ? startPriority : a.id.compareTo(b.id);
  });
  return events;
}

Map<DateTime, DateTime> _followingStarts(List<DateTime> times) => {
  for (var i = 0; i + 1 < times.length; i++) times[i]: times[i + 1],
};

// On wake, consume the complete overdue batch but display only its latest
// ordinary event. Digests use an independent slot and do not replace it.
List<ScheduleEvent> selectDueEvents(
  List<ScheduleEvent> events,
  DateTime after,
  DateTime now,
) {
  final due = events
      .where((e) => e.time.isAfter(after) && !e.time.isAfter(now))
      .toList();
  ScheduleEvent? ordinary;
  ScheduleEvent? digest;
  for (final e in due) {
    if (e.isDigest) {
      if (digest == null || !e.time.isBefore(digest.time)) digest = e;
    } else {
      if (ordinary == null || !e.time.isBefore(ordinary.time)) ordinary = e;
    }
  }
  return [?digest, ?ordinary];
}

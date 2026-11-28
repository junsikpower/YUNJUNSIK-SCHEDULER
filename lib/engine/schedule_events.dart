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
  });

  bool isChecklistItemOn(DateTime day) =>
      title == scheduleStartTitle && sameScheduleDay(time, day);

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
  };
}

bool sameScheduleDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

List<ScheduleEvent> completedTimeChecklist(
  List<ScheduleEvent> events,
  DateTime now, {
  ScheduleEvent? before,
}) => [
  for (final event in events)
    if (event.isChecklistItemOn(now) &&
        !(event.checkAt ?? event.time).isAfter(now) &&
        (before == null ||
            event.time.isBefore(before.planStart ?? before.time)))
      event,
];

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

  final times = {
    for (final plan in plans)
      for (final block in plan.blocks)
        if (block.startTime != null) clock(plan, block.startTime!),
  }.toList()..sort();
  final followingStarts = <DateTime, DateTime>{
    for (var i = 0; i + 1 < times.length; i++)
      if (sameScheduleDay(times[i], times[i + 1])) times[i]: times[i + 1],
  };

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
        final next = followingStarts[start];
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

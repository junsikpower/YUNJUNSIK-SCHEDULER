import 'dart:convert';
import 'schedule_parser.dart';

class ScheduleEvent {
  final int id;
  final DateTime time;
  final String title;
  final String body;
  final String dateLabel;
  final String sourceText;
  final bool isDigest;
  const ScheduleEvent({
    required this.id,
    required this.time,
    required this.title,
    required this.body,
    required this.dateLabel,
    required this.sourceText,
    this.isDigest = false,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'time': time.millisecondsSinceEpoch,
    'title': title,
    'body': body,
    'dateLabel': dateLabel,
    'sourceText': sourceText,
    'isDigest': isDigest,
  };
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
  void add(
    DateTime time,
    String kind,
    DayPlan plan,
    String body,
    String source,
  ) {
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
            : '지금 할 계획',
        body: body,
        sourceText: source,
        dateLabel: plan.dateLabel,
        isDigest: kind == 'digest',
      ),
    );
  }

  for (final plan in plans) {
    final date = plan.parsedDate;
    DateTime clock(ParsedTime t) =>
        DateTime(date.year, date.month, date.day, t.hour, t.minute);
    final starts =
        plan.blocks
            .where((b) => b.startTime != null)
            .map((b) => clock(b.startTime!))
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
      if (block.startTime != null) {
        add(clock(block.startTime!), 'start', plan, label, block.rawText);
      }
      if (block.endTime != null) {
        add(clock(block.endTime!), 'end', plan, '$label 시간 종료', block.rawText);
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

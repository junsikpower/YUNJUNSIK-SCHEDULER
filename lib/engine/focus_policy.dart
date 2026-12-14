import 'package:shared_preferences/shared_preferences.dart';

import 'schedule_events.dart';

/// The ordinary checklist and the overnight gate have different boundaries.
/// The editor can hand off an hour early; blocking ends at the *briefing*.
/// Missing dates never count as a briefing. Persist only the locked heading,
/// so a newly added plan (including a weekly copy) can release it immediately.
({DateTime? locked, bool released}) focusGate(
  List<ScheduleEvent> events,
  DateTime now, {
  DateTime? previous,
}) {
  final latest = latestStartedSection(events, now);
  DateTime? locked = previous;
  if (latest != null && (previous == null || latest.isAfter(previous))) {
    DateTime? end;
    for (final event in events) {
      if (!event.isChecklistItemOn(latest)) continue;
      final at = event.sectionEnd ?? event.checkAt ?? event.time;
      if (end == null || at.isAfter(end)) end = at;
    }
    locked = end != null && !now.isBefore(end) ? latest : null;
  }
  if (locked == null) return (locked: null, released: false);
  final tomorrow = DateTime(locked.year, locked.month, locked.day + 1);
  final through = now.add(const Duration(minutes: 30));
  final released = events.any(
    (e) =>
        e.title == scheduleStartTitle &&
        !e.checklistDate.isBefore(tomorrow) &&
        !e.time.isAfter(through),
  );
  return (locked: released ? null : locked, released: released);
}

class FocusPolicy {
  static const _lock = 'tta_night_lock';
  static const _sites = 'tta_blocked_sites';
  static const _frozen = 'tta_sites_before_next_plan';
  final SharedPreferences _prefs;
  const FocusPolicy(this._prefs);

  List<String> get selected => _prefs.getStringList(_sites) ?? const [];

  Future<({DateTime? locked, bool released})> gate(
    List<ScheduleEvent> events,
    DateTime now,
  ) async {
    final stored = _prefs.getString(_lock);
    final old = stored == null ? null : DateTime.tryParse(stored);
    final state = focusGate(events, now, previous: old);
    // Keep the anchor through the half-hour window: removing or postponing
    // the upcoming plan must restore the lock until a real start occurs.
    final lock = state.released
        ? old ?? latestStartedSection(events, now)
        : state.locked;
    if (lock != old) {
      if (lock != null) {
        await _prefs.setString(_lock, lock.toIso8601String());
      } else {
        await _prefs.remove(_lock);
      }
    }
    return state;
  }

  /// A pending change has the *original* list and the edit timestamp.
  /// A text edit, alarm toggle, digest, completion sync or restart is not a
  /// new start. Promote once at the next actual start, even after sleep.
  Future<List<String>> effective(
    List<ScheduleEvent> events,
    DateTime now,
  ) async {
    final held = _prefs.getStringList(_frozen);
    if (held == null || held.isEmpty) return selected;
    final editedAt = int.parse(held.first);
    if (events.any(
      (e) =>
          e.title == scheduleStartTitle &&
          e.time.millisecondsSinceEpoch > editedAt &&
          !e.time.isAfter(now),
    )) {
      await _prefs.remove(_frozen);
      return selected;
    }
    return held.skip(1).toList();
  }

  Future<void> select(
    List<String> next,
    List<ScheduleEvent> events,
    DateTime now,
  ) async {
    final original = await effective(events, now);
    if (!await _prefs.setStringList(_frozen, [
          now.millisecondsSinceEpoch.toString(),
          ...original,
        ]) ||
        !await _prefs.setStringList(_sites, next)) {
      throw StateError('차단 사이트를 저장할 수 없어요.');
    }
  }
}

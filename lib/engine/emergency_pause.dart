import 'package:shared_preferences/shared_preferences.dart';

typedef EmergencyState = ({int remaining, DateTime? until, bool hasSession});

class EmergencyPause {
  static const duration = Duration(minutes: 20);
  static const limit = 2;
  static const _key = 'tta_emergency_pause_v1';
  final SharedPreferences _prefs;
  const EmergencyPause(this._prefs);

  Future<EmergencyState> state(
    DateTime? session,
    DateTime now, {
    bool start = false,
  }) async {
    final before = _prefs.getStringList(_key) ?? const <String>[];
    var anchor = before.elementAtOrNull(0) ?? '';
    var used = int.tryParse(before.elementAtOrNull(1) ?? '') ?? 0;
    var end = int.tryParse(before.elementAtOrNull(2) ?? '') ?? 0;
    final ms = now.millisecondsSinceEpoch;
    if (end <= ms || end > ms + duration.inMilliseconds) end = 0;
    final next = session?.toIso8601String().split('T').first;
    if (next != null && next.compareTo(anchor) > 0) {
      anchor = next;
      used = 0;
    }
    if (start) {
      if (anchor.isEmpty || used >= limit || end != 0) {
        throw StateError('지금은 임시 해제를 시작할 수 없어요.');
      }
      used++;
      end = ms + duration.inMilliseconds;
    }
    final snapshot = [anchor, '$used', '$end'];
    if (anchor.isNotEmpty &&
        before.join('|') != snapshot.join('|') &&
        !await _prefs.setStringList(_key, snapshot)) {
      throw StateError('임시 해제를 저장할 수 없어요.');
    }
    return (
      remaining: limit - used,
      until: end == 0 ? null : DateTime.fromMillisecondsSinceEpoch(end),
      hasSession: anchor.isNotEmpty,
    );
  }
}

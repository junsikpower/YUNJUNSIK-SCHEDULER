import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

String completionDay(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

// These docs share the owner's existing entries permissions. They have no
// updatedAt, so the ordered schedule query never treats one as a schedule.
String completionDocument(String day) => 'completion-$day';

const _statePrefix = 'tta_completion_sync_';
const _deviceKey = 'tta_completion_writer';
final _field = RegExp(r'^p(\d+)_([a-f0-9]{32})$');
final _legacy = RegExp(r'^l(\d+)$');

({int stamp, bool done})? _operation(Object? input) {
  if (input is! String) return null;
  final parts = input.split(':');
  if (parts.length != 2 || (parts[1] != '0' && parts[1] != '1')) return null;
  final stamp = int.tryParse(parts[0]);
  return stamp == null || stamp < 0
      ? null
      : (stamp: stamp, done: parts[1] == '1');
}

bool _merge(Map<String, Object?> target, Map<String, Object?> incoming) {
  var changed = false;
  for (final entry in incoming.entries) {
    if (_legacy.hasMatch(entry.key) && entry.value == true) {
      if (target[entry.key] != true) {
        target[entry.key] = true;
        changed = true;
      }
    } else if (_field.hasMatch(entry.key)) {
      final next = _operation(entry.value);
      if (next != null &&
          next.stamp > (_operation(target[entry.key])?.stamp ?? -1)) {
        target[entry.key] = entry.value;
        changed = true;
      }
    }
  }
  return changed;
}

Map<int, ({int stamp, bool done, String writer})> _latest(
  Map<String, Object?> fields,
) {
  final latest = <int, ({int stamp, bool done, String writer})>{};
  for (final entry in fields.entries) {
    final match = _field.firstMatch(entry.key);
    final value = _operation(entry.value);
    if (match == null || value == null) continue;
    final id = int.tryParse(match.group(1)!);
    if (id == null) continue;
    final writer = match.group(2)!;
    final best = latest[id];
    if (best == null ||
        value.stamp > best.stamp ||
        (value.stamp == best.stamp && writer.compareTo(best.writer) > 0)) {
      latest[id] = (stamp: value.stamp, done: value.done, writer: writer);
    }
  }
  return latest;
}

class _DayState {
  final Map<String, Object?> fields = {};
  final Set<String> pending = {};
}

/// Durable, field-scoped completion sync for the desktop client. Android's
/// native alarm and app-blocker use the same document and field format.
class CompletionSync {
  final SharedPreferences prefs;
  final CollectionReference<Map<String, dynamic>> entries;
  final void Function() onChanged;
  final _states = <String, _DayState>{};
  String? _day, _writer;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _subscription;
  Future<void> _queue = Future.value();
  bool _flushing = false, _closed = false;
  DateTime? _retryWriteAt, _retryReadAt;

  CompletionSync(this.prefs, this.entries, {required this.onChanged});

  Future<void> _serial(Future<void> Function() run) {
    final operation = _queue.catchError((Object _) {}).then((_) async {
      if (!_closed) await run();
    });
    _queue = operation;
    return operation;
  }

  _DayState _load(String day) => _states.putIfAbsent(day, () {
    final state = _DayState();
    final raw = prefs.getString('$_statePrefix$day');
    if (raw != null) {
      try {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        _merge(state.fields, Map<String, Object?>.from(data['fields'] as Map));
        state.pending.addAll(
          (data['pending'] as List).whereType<String>().where(
            state.fields.containsKey,
          ),
        );
      } on FormatException {
        // A malformed local cache can be recovered from the cloud.
      } on TypeError {
        // Older or invalid local data should not disable the checklist.
      }
    }
    return state;
  });

  Future<void> _persist(String day, _DayState state) async {
    if (!await prefs.setString(
      '$_statePrefix$day',
      jsonEncode({'fields': state.fields, 'pending': state.pending.toList()}),
    )) {
      throw StateError('완료 기록을 저장할 수 없어요.');
    }
  }

  Set<int> completed(String day) {
    final state = _load(day);
    final explicit = _latest(state.fields);
    return {
      for (final entry in explicit.entries)
        if (entry.value.done) entry.key,
      for (final key in state.fields.keys)
        if (int.tryParse(_legacy.firstMatch(key)?.group(1) ?? '')
            case final int id)
          if (!explicit.containsKey(id)) id,
    };
  }

  Future<void> activate(String day, Iterable<int> legacy) => _serial(() async {
    if (_day != day) {
      await _subscription?.cancel();
      _subscription = null;
      _day = day;
      _retryReadAt = null;
      // Load prior-day writes that were still waiting when the process stopped.
      for (final key in prefs.getKeys().where(
        (key) => key.startsWith(_statePrefix),
      )) {
        _load(key.substring(_statePrefix.length));
      }
      for (final entry in _states.entries.toList()) {
        if (entry.key.compareTo(day) < 0 && entry.value.pending.isEmpty) {
          await prefs.remove('$_statePrefix${entry.key}');
          _states.remove(entry.key);
        }
      }
    }
    final state = _load(day);
    var migrated = false;
    for (final id in legacy) {
      if (state.fields.containsKey('l$id')) continue;
      state.fields['l$id'] = true;
      state.pending.add('l$id');
      migrated = true;
    }
    if (migrated) await _persist(day, state);
    if (_subscription == null &&
        !(_retryReadAt?.isAfter(DateTime.now()) ?? false)) {
      _listen(day);
    }
    _flush();
  });

  void _listen(String day) {
    _subscription = entries
        .doc(completionDocument(day))
        .snapshots()
        .listen(
          (snapshot) {
            final incoming = snapshot.data();
            if (incoming == null) return;
            unawaited(
              _serial(() async {
                if (_day != day) return;
                final state = _load(day);
                final before = completed(day);
                if (!_merge(state.fields, incoming)) return;
                await _persist(day, state);
                final after = completed(day);
                if (before.length != after.length ||
                    !before.containsAll(after)) {
                  onChanged();
                }
              }).catchError((Object _) {}),
            );
          },
          onError: (Object _) {
            if (_day != day) return;
            _subscription = null;
            _retryReadAt = DateTime.now().add(const Duration(seconds: 15));
          },
          cancelOnError: true,
        );
  }

  Future<void> set(String day, int id, bool done) => _serial(() async {
    if (_writer == null) {
      final random = Random.secure();
      final writer =
          prefs.getString(_deviceKey) ??
          List.generate(
            16,
            (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
          ).join();
      if (!await prefs.setString(_deviceKey, writer)) {
        throw StateError('완료 기록을 저장할 수 없어요.');
      }
      _writer = writer;
    }
    final state = _load(day);
    final stamp = max(
      DateTime.now().millisecondsSinceEpoch,
      (_latest(state.fields)[id]?.stamp ?? 0) + 1,
    );
    final field = 'p${id}_$_writer';
    final oldValue = state.fields[field];
    final wasPending = state.pending.contains(field);
    state.fields[field] = '$stamp:${done ? 1 : 0}';
    state.pending.add(field);
    try {
      await _persist(day, state);
    } catch (_) {
      if (oldValue == null) {
        state.fields.remove(field);
      } else {
        state.fields[field] = oldValue;
      }
      if (!wasPending) state.pending.remove(field);
      rethrow;
    }
    _flush();
  });

  void _flush() {
    if (_flushing || (_retryWriteAt?.isAfter(DateTime.now()) ?? false)) return;
    final next = _states.entries
        .where((entry) => entry.value.pending.isNotEmpty)
        .firstOrNull;
    if (next == null) return;
    final day = next.key;
    final fields = {
      for (final key in next.value.pending) key: next.value.fields[key],
    };
    _flushing = true;
    unawaited(() async {
      try {
        await entries
            .doc(completionDocument(day))
            .set(fields, SetOptions(merge: true));
        await _serial(() async {
          final state = _load(day);
          for (final entry in fields.entries) {
            if (state.fields[entry.key] == entry.value) {
              state.pending.remove(entry.key);
            }
          }
          await _persist(day, state);
        });
      } catch (_) {
        _retryWriteAt = DateTime.now().add(const Duration(seconds: 15));
      } finally {
        _flushing = false;
        if (!_closed) _flush();
      }
    }());
  }

  Future<void> close() async {
    _closed = true;
    await _subscription?.cancel();
    await _queue.catchError((Object _) {});
  }
}

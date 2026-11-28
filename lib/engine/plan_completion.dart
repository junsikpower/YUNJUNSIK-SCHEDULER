import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

import 'schedule_events.dart';

typedef PlanCompletionItem = ({int id, DateTime time, String label, bool done});
typedef BlockedApp = ({String id, String label});

class PlanCompletion {
  static const _channel = MethodChannel('tta/scheduler');
  static final checklist = ValueNotifier<List<PlanCompletionItem>>([]);
  static bool get supported => Platform.isAndroid || Platform.isWindows;
  static const _windowsApps = 'tta_blocked_executables';
  static const _windowsChecks = 'tta_completed_plans';

  static List<ScheduleEvent> _events = [];
  static String? _day;
  static final _completed = <int>{};
  static bool? _blocking;
  static bool _refreshing = false;
  static Future<void> _writes = Future.value();

  static Future<void> refresh(List<ScheduleEvent> events) async {
    _events = events;
    if (_refreshing) return;
    _refreshing = true;
    try {
      await _readChecklist();
    } finally {
      _refreshing = false;
    }
  }

  static Future<void> _readChecklist() async {
    if (Platform.isAndroid) {
      final rows = await _channel.invokeListMethod<Map<Object?, Object?>>(
        'planChecklist',
      );
      _publish([
        for (final row in rows ?? <Map<Object?, Object?>>[])
          (
            id: row['id'] as int,
            time: DateTime.fromMillisecondsSinceEpoch(row['time'] as int),
            label: row['label'] as String,
            done: row['done'] == true,
          ),
      ]);
      return;
    }
    final now = DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    final today = '${now.year}-${now.month}-${now.day}';
    if (_day != today) {
      _day = today;
      final cache = prefs.getStringList(_windowsChecks) ?? [];
      _completed.clear();
      if (cache.firstOrNull == today) {
        _completed.addAll(cache.skip(1).map(int.tryParse).whereType<int>());
      }
    }
    final rows = [
      for (final event in completedTimeChecklist(_events, now))
        (
          id: event.id,
          time: event.time,
          label: event.body,
          done: _completed.contains(event.id),
        ),
    ];
    _publish(rows);
    final blocked = rows.any((item) => !item.done);
    if (Platform.isWindows && _blocking != blocked) {
      await _applyWindowsBlock(
        prefs.getStringList(_windowsApps) ?? [],
        blocked,
      );
      _blocking = blocked;
    }
  }

  static void _publish(List<PlanCompletionItem> rows) {
    if (!listEquals(checklist.value, rows)) checklist.value = rows;
  }

  static Future<void> setCompleted(int id, bool done) {
    final write = _writes.catchError((Object _) {}).then((_) async {
      if (Platform.isAndroid) {
        await _channel.invokeMethod<void>('setPlanCompleted', {
          'id': id,
          'done': done,
        });
      } else {
        final row = checklist.value.where((item) => item.id == id).firstOrNull;
        if (row == null || !sameScheduleDay(row.time, DateTime.now())) return;
        if (done) {
          _completed.add(id);
        } else {
          _completed.remove(id);
        }
        final prefs = await SharedPreferences.getInstance();
        if (!await prefs.setStringList(_windowsChecks, [
          _day!,
          ..._completed.map((e) => '$e'),
        ])) {
          if (done) {
            _completed.remove(id);
          } else {
            _completed.add(id);
          }
          throw StateError('완료 기록을 저장할 수 없어요.');
        }
      }
      await _readChecklist();
    });
    _writes = write;
    return write;
  }

  static Future<({List<BlockedApp> apps, Set<String> selected, bool enabled})>
  appSettings() async {
    if (Platform.isAndroid) {
      final state = (await _channel.invokeMapMethod<String, dynamic>(
        'focusSettings',
      ))!;
      return (
        apps: [
          for (final app in state['apps'] as List)
            (id: app['id'] as String, label: app['label'] as String),
        ],
        selected: (state['selected'] as List).cast<String>().toSet(),
        enabled: state['enabled'] == true,
      );
    }
    final prefs = await SharedPreferences.getInstance();
    final selected = prefs.getStringList(_windowsApps) ?? [];
    return (
      apps: [
        for (final id in selected) (id: id, label: path.windows.basename(id)),
      ],
      selected: selected.toSet(),
      enabled: Platform.isWindows,
    );
  }

  static Future<void> setApps(Set<String> selected) async {
    final apps = selected.toList();
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('setBlockedApps', apps);
    } else if (Platform.isWindows) {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setStringList(_windowsApps, apps)) {
        throw StateError('차단 앱을 저장할 수 없어요.');
      }
      await _applyWindowsBlock(apps, checklist.value.any((item) => !item.done));
    }
  }

  static Future<void> openAndroidSettings() =>
      _channel.invokeMethod<void>('openAccessibilitySettings');

  static Future<String?> chooseWindowsApp() =>
      _channel.invokeMethod<String>('chooseBlockedExecutable');

  static Future<void> _applyWindowsBlock(List<String> apps, bool blocked) =>
      _channel.invokeMethod<void>('applyFocusBlock', {
        'apps': apps,
        'blocked': blocked,
      });
}

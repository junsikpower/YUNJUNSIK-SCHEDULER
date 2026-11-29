import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'browser_focus_bridge.dart';
import 'completion_sync.dart';
import 'firestore_service.dart';
import 'schedule_events.dart';

typedef PlanCompletionItem = ({int id, DateTime time, String label, bool done});
typedef BlockedApp = ({String id, String label});

class PlanCompletion {
  static const _channel = MethodChannel('tta/scheduler');
  static final checklist = ValueNotifier<List<PlanCompletionItem>>([]);
  static final browser = BrowserFocusBridge();
  static const _windowsSites = 'tta_blocked_sites';
  static const _windowsChecks = 'tta_completed_plans';

  static List<ScheduleEvent> _events = [];
  static CompletionSync? _sync;
  static Future<void> _pending = Future.value();
  static DateTime? _windowsReviewedThrough;
  static bool _windowsReviewOpen = false;

  static void advanceWindowsReview(DateTime through) {
    _windowsReviewedThrough = through;
  }

  static void setWindowsReviewOpen(bool open) {
    _windowsReviewOpen = open;
    if (open) browser.update([]);
  }

  static Future<void> _enqueue(Future<void> Function() run) {
    final operation = _pending.catchError((Object _) {}).then((_) => run());
    _pending = operation;
    return operation;
  }

  static Future<void> startWindows() async {
    _sync ??= CompletionSync(
      await SharedPreferences.getInstance(),
      FirestoreService.scheduleEntries,
      onChanged: () => unawaited(refresh().catchError((Object _) {})),
    );
  }

  static Future<void> stopWindows() async {
    final sync = _sync;
    _sync = null;
    _windowsReviewedThrough = null;
    _windowsReviewOpen = false;
    await sync?.close();
  }

  static Future<void> refresh([List<ScheduleEvent>? events]) =>
      _enqueue(() async {
        if (events != null) _events = events;
        await _readChecklist();
      });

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
    if (!Platform.isWindows) return;
    final now = DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    final section = checklistSection(_events, now);
    final day = completionDay(section);
    final legacyDay = '${section.year}-${section.month}-${section.day}';
    final cache = prefs.getStringList(_windowsChecks) ?? [];
    final sync = _sync;
    if (sync == null) return;
    await sync.activate(
      day,
      cache.firstOrNull == legacyDay
          ? cache.skip(1).map(int.tryParse).whereType<int>()
          : const <int>[],
    );
    final completed = sync.completed(day);
    final elapsed = completedTimeChecklist(_events, now);
    final rows = [
      for (final event in elapsed)
        (
          id: event.id,
          time: event.time,
          label: event.body,
          done: completed.contains(event.id),
        ),
    ];
    _publish(rows);
    final reviewedThrough = _windowsReviewedThrough ?? now;
    final mustBlock =
        !_windowsReviewOpen &&
        elapsed.any(
          (event) =>
              !completed.contains(event.id) &&
              !(event.checkAt ?? event.time).isAfter(reviewedThrough),
        );
    browser.update(mustBlock ? _loadSites(prefs) : []);
  }

  static void _publish(List<PlanCompletionItem> rows) {
    if (!listEquals(checklist.value, rows)) checklist.value = rows;
  }

  static Future<void> setCompleted(int id, bool done) => _enqueue(() async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('setPlanCompleted', {
        'id': id,
        'done': done,
      });
    } else {
      final now = DateTime.now();
      final event = completedTimeChecklist(
        _events,
        now,
      ).where((event) => event.id == id).firstOrNull;
      if (event == null) return;
      await _sync?.set(completionDay(event.checklistDate), id, done);
    }
    await _readChecklist();
  });

  static Future<
    ({
      List<BlockedApp> apps,
      Set<String> selected,
      bool enabled,
      bool connected,
      int pendingChecks,
    })
  >
  appSettings() async {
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
      connected: state['connected'] == true,
      pendingChecks: state['pendingChecks'] as int? ?? 0,
    );
  }

  static Future<void> setApps(Set<String> selected) =>
      _channel.invokeMethod<void>('setBlockedApps', selected.toList());

  static Future<void> openAndroidSettings() =>
      _channel.invokeMethod<void>('openAccessibilitySettings');

  static List<BlockedSite> _loadSites(SharedPreferences prefs) => [
    for (final address in prefs.getStringList(_windowsSites) ?? <String>[])
      BlockedSite.parse(address),
  ];

  static Future<List<BlockedSite>> loadSites() async =>
      _loadSites(await SharedPreferences.getInstance());

  static Future<void> setSites(List<BlockedSite> sites) => _enqueue(() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setStringList(
      _windowsSites,
      sites.map((site) => site.address).toList(),
    )) {
      throw StateError('차단 사이트를 저장할 수 없어요.');
    }
    await _readChecklist();
  });
}

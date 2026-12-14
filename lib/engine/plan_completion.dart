import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'browser_focus_bridge.dart';
import 'completion_sync.dart';
import 'firestore_service.dart';
import 'emergency_pause.dart';
import 'focus_policy.dart';
import 'schedule_events.dart';

typedef PlanCompletionItem = ({int id, DateTime time, String label, bool done});
typedef BlockedApp = ({String id, String label});

class PlanCompletion {
  static const _channel = MethodChannel('tta/scheduler');
  static final checklist = ValueNotifier<List<PlanCompletionItem>>([]);
  static final browser = BrowserFocusBridge();
  static final emergencyPause =
      ValueNotifier<({int remaining, DateTime? until, bool available})?>(null);
  static bool _windowsBlockRequired = false;
  static bool _paused = false;
  static DateTime Function() _clock = DateTime.now;
  static bool _nightLock = false;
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
    if (open && !_nightLock && focusGate(_events, _clock()).locked == null) {
      browser.update([]);
    }
  }

  static Future<void> _enqueue(Future<void> Function() run) {
    final operation = _pending.catchError((Object _) {}).then((_) => run());
    _pending = operation;
    return operation;
  }

  static Future<void> startWindows({DateTime Function()? clock}) async {
    _clock = clock ?? DateTime.now;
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
    _nightLock = false;
    _windowsBlockRequired = false;
    _paused = false;
    emergencyPause.value = null;
    _clock = DateTime.now;
    _events = [];
    await sync?.close();
  }

  static Future<void> refresh([List<ScheduleEvent>? events]) =>
      _enqueue(() async {
        if (events != null) {
          if (Platform.isWindows && _events.isNotEmpty) {
            // A sync can replace the last section just after it expired.
            final policy = FocusPolicy(await SharedPreferences.getInstance());
            final now = _clock();
            await policy.gate(_events, now);
            await policy.effective(_events, now);
          }
          _events = events;
        }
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
      final pause = await _channel.invokeMapMethod<String, dynamic>(
        'emergencyPause',
      );
      if (pause != null) {
        final until = pause['until'] as int;
        emergencyPause.value = (
          remaining: pause['remaining'] as int,
          until: until == 0 ? null : DateTime.fromMillisecondsSinceEpoch(until),
          available: pause['available'] == true,
        );
      }
      return;
    }
    if (!Platform.isWindows) return;
    final now = _clock();
    final prefs = await SharedPreferences.getInstance();
    final policy = FocusPolicy(prefs);
    final gate = await policy.gate(_events, now);
    final sites = (await policy.effective(
      _events,
      now,
    )).map(BlockedSite.parse).toList();
    _nightLock = gate.locked != null;
    // A final alarm, its open dialog and completion sync never lift this lock.
    final pause = await EmergencyPause(
      prefs,
    ).state(latestStartedSection(_events, now), now);
    final expired = _paused && pause.until == null;
    _paused = pause.until != null;
    if (_nightLock && !_paused) browser.update(sites, overnight: true);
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
        _nightLock ||
        (!gate.released &&
            !_windowsReviewOpen &&
            elapsed.any(
              (event) =>
                  !completed.contains(event.id) &&
                  !(event.checkAt ?? event.time).isAfter(reviewedThrough),
            ));
    _windowsBlockRequired = mustBlock && sites.isNotEmpty && pause.hasSession;
    emergencyPause.value = (
      remaining: pause.remaining,
      until: pause.until,
      available: _windowsBlockRequired,
    );
    browser.update(
      mustBlock && !_paused ? sites : [],
      overnight: _nightLock && !_paused,
      recheckOpenTabs: expired && mustBlock,
    );
  }

  static Future<void> startEmergencyPause() => _enqueue(() async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('startEmergencyPause');
    } else if (Platform.isWindows) {
      await _readChecklist();
      if (!_windowsBlockRequired || _paused) throw StateError('Not blocked');
      final now = _clock();
      await EmergencyPause(
        await SharedPreferences.getInstance(),
      ).state(latestStartedSection(_events, now), now, start: true);
    }
    await _readChecklist();
  });

  static void _publish(List<PlanCompletionItem> rows) {
    if (!listEquals(checklist.value, rows)) checklist.value = rows;
  }

  /// Android writes directly inside the native end-review card.
  static Future<void> setCompleted(
    int id,
    bool done, {
    required DateTime reviewAt,
  }) => _enqueue(() async {
    if (!Platform.isWindows || !_windowsReviewOpen) return;
    final now = _clock();
    if (reviewAt.isAfter(now) ||
        !_events.any(
          (e) =>
              e.title == scheduleStartTitle &&
                  (e.checkAt ?? e.time) == reviewAt ||
              e.title == '계획 종료' && e.time == reviewAt,
        )) {
      return;
    }
    final event = completedTimeChecklist(_events, now)
        .where((e) => e.id == id && !(e.checkAt ?? e.time).isAfter(reviewAt))
        .firstOrNull;
    if (event == null) return;
    await _sync?.set(completionDay(event.checklistDate), id, done);
    await _readChecklist();
  });

  static Future<
    ({
      List<BlockedApp> apps,
      Set<String> selected,
      bool enabled,
      bool connected,
      int pendingChecks,
      bool overnight,
      bool activeSelection,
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
      overnight: state['overnight'] == true,
      activeSelection: state['activeSelection'] == true,
    );
  }

  static Future<void> setApps(Set<String> selected) =>
      _channel.invokeMethod<void>('setBlockedApps', selected.toList());

  static Future<void> openAndroidSettings() =>
      _channel.invokeMethod<void>('openAccessibilitySettings');

  static Future<List<BlockedSite>> loadSites() async => FocusPolicy(
    await SharedPreferences.getInstance(),
  ).selected.map(BlockedSite.parse).toList();

  static Future<void> setSites(List<BlockedSite> sites) => _enqueue(() async {
    final prefs = await SharedPreferences.getInstance();
    await FocusPolicy(
      prefs,
    ).select(sites.map((site) => site.address).toList(), _events, _clock());
    await _readChecklist();
  });
}

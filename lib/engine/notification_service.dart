import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:local_notifier/local_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';
import 'schedule_parser.dart';
import 'schedule_events.dart';
import 'plan_completion.dart';
import 'weekly_fallback.dart';
import '../widgets/plan_checklist.dart';

final globalMessengerKey = GlobalKey<ScaffoldMessengerState>();
final scheduleNavigatorKey = GlobalKey<NavigatorState>();
final editRequestNotifier = ValueNotifier<Map<String, dynamic>?>(null);
final alarmCenterRequest = ValueNotifier(0);

class NotificationRuntimeReport {
  final DateTime updatedAt;
  final bool? androidNotificationPermission, androidExactAlarmAllowed;
  final int requestedCount, successCount, failedCount, pendingCount;
  final List<String> logs;
  const NotificationRuntimeReport({
    required this.updatedAt,
    this.androidNotificationPermission,
    this.androidExactAlarmAllowed,
    this.requestedCount = 0,
    this.successCount = 0,
    this.failedCount = 0,
    this.pendingCount = 0,
    this.logs = const [],
  });
  factory NotificationRuntimeReport.initial() =>
      NotificationRuntimeReport(updatedAt: DateTime.now());
}

class NotificationService {
  static const channel = MethodChannel('tta/scheduler');
  static final diagnosticsNotifier = ValueNotifier(
    NotificationRuntimeReport.initial(),
  );
  static final _plugin = FlutterLocalNotificationsPlugin();
  static final _logs = <String>[];
  static final _disabled = <int>{};
  static List<ScheduleEvent> _events = [];
  static Timer? _ticker;
  static DateTime? _checkpoint;
  static Future<void> _queue = Future.value();
  static bool _pumping = false;
  static bool _initialized = false;
  static bool _refreshing = false;
  static int _generation = 0;
  static int currentRevision = 0;
  static Future<void> Function()? onReconcile;
  static Future<bool> Function()? onWeeklyFallback;
  static DateTime? _fallbackAt, _lastFallbackAttempt, _lastChecklistRefresh;
  static bool _runningFallback = false;
  static final _popupEvent = ValueNotifier<ScheduleEvent?>(null);
  static DialogRoute<void>? _popupRoute;
  static Timer? _popupTimeout;
  @visibleForTesting
  static void resetForTesting(DateTime checkpoint) {
    _ticker?.cancel();
    _ticker = null;
    _popupTimeout?.cancel();
    _checkpoint = checkpoint;
    _queue = Future.value();
    _pumping = false;
    _refreshing = false;
    _generation = 0;
    _events = [];
    onReconcile = null;
    onWeeklyFallback = null;
    _fallbackAt = null;
    _lastFallbackAttempt = null;
    _lastChecklistRefresh = null;
  }

  static bool? _notifications, _exact;
  static int _requested = 0, _success = 0;

  static void _log(String value) {
    _logs.add('${DateTime.now().toIso8601String()} $value');
    if (_logs.length > 60) _logs.removeAt(0);
  }

  static Future<void> initializeForBackground() => initialize();
  static Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    final prefs = await SharedPreferences.getInstance();
    _disabled.addAll(
      (prefs.getStringList('tta_disabled_events') ?? []).map(int.parse),
    );
    final stamp = prefs.getInt('tta_delivery_checkpoint');
    _checkpoint = stamp == null
        ? DateTime.now()
        : DateTime.fromMillisecondsSinceEpoch(stamp);
    if (Platform.isWindows) {
      PlanCompletion.advanceWindowsReview(_checkpoint!);
      await PlanCompletion.startWindows();
      await localNotifier.setup(
        appName: '윤준식 스케줄러',
        shortcutPolicy: ShortcutPolicy.requireCreate,
      );
      try {
        await PlanCompletion.browser.start(openAlarmCenter: _openAlarmCenter);
      } catch (e) {
        _log('브라우저 확장 연결을 열 수 없어요: $e');
      }
      if (const bool.fromEnvironment('dart.vm.product')) {
        final result = await Process.run('reg', [
          'add',
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run',
          '/v',
          'TtaSchedulerV2',
          '/t',
          'REG_SZ',
          '/d',
          '"${Platform.resolvedExecutable}"',
          '/f',
        ]);
        if (result.exitCode != 0) _log('로그인 시 자동 실행 등록을 확인해주세요.');
      }
    }
    if (Platform.isAndroid) {
      await _plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_stat_planner'),
        ),
      );
      // Remove reservations owned by the previous plugin receiver once, before
      // handing ownership to the native scheduler. Digests use separate slots.
      if (prefs.getBool('tta_native_migrated') != true) {
        await _plugin.cancelAll();
        await prefs.setBool('tta_native_migrated', true);
      }
    }
    channel.setMethodCallHandler((call) async {
      if (call.method == 'editPlan') {
        editRequestNotifier.value = Map<String, dynamic>.from(
          call.arguments as Map,
        );
      }
      if (call.method == 'resumed') {
        await reconcile();
      }
      if (call.method == 'planCompletionChanged') {
        await refreshCompletion();
      }
      if (call.method == 'openAlarmCenter') {
        _openAlarmCenter();
      }
    });
    if (Platform.isAndroid) {
      final pending = await channel.invokeMapMethod<String, dynamic>(
        'takeEditRequest',
      );
      if (pending != null) editRequestNotifier.value = pending;
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _pump());
    await refreshDiagnostics();
  }

  static Future<void> openInitialAlarmCenter() async {
    if (Platform.isAndroid &&
        await channel.invokeMethod<bool>('takeAlarmCenterRequest') == true) {
      _openAlarmCenter();
    }
  }

  static void _openAlarmCenter() {
    scheduleNavigatorKey.currentState?.popUntil((route) => route.isFirst);
    alarmCenterRequest.value++;
    if (Platform.isWindows) {
      unawaited(() async {
        try {
          await windowManager.show();
          await windowManager.focus();
        } catch (e) {
          _log('알림 센터 창을 열 수 없어요: $e');
        }
      }());
    }
  }

  static Future<void> requestPermissionsOnAppStart() async {
    if (!Platform.isAndroid) return;
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await android?.requestNotificationsPermission();
    await android?.requestExactAlarmsPermission();
    await refreshDiagnostics();
  }

  static Future<void> requestOverlayPermission() async {
    if (Platform.isAndroid) {
      await channel.invokeMethod('requestOverlayPermission');
    }
  }

  static Future<Map<String, dynamic>> permissionStatus() async =>
      Platform.isAndroid
      ? Map<String, dynamic>.from(await channel.invokeMethod('status') as Map)
      : {'desktop': true};

  static Future<void> reconcile() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      await onReconcile?.call();
      await _pump(forceRefresh: true);
    } catch (e) {
      _log('복귀 동기화 대기: $e');
    } finally {
      _refreshing = false;
    }
  }

  static Future<void> scheduleDocument(
    String text,
    List<Map<String, String>> archives,
  ) {
    final combined = [
      text,
      ...archives.map((a) => a['content'] ?? ''),
    ].join('\n\n');
    return scheduleAlarms(
      ScheduleParser.parse(combined),
      fallbackAt: WeeklyFallback.next(text, archives, DateTime.now())?.deadline,
    );
  }

  static Future<void> scheduleAlarms(
    List<DayPlan> plans, {
    DateTime? fallbackAt,
  }) {
    final generation = ++_generation;
    final revision = currentRevision;
    final events = buildScheduleEvents(plans);
    final operation = _queue
        .catchError((Object e) {
          _log('$e');
        })
        .then((_) async {
          if (generation != _generation) return;
          _events = events;
          _fallbackAt = fallbackAt;
          final now = DateTime.now();
          final future = events
              .where((e) => e.time.isAfter(now) && !_disabled.contains(e.id))
              .take(400)
              .toList();
          _requested = future.length;
          _success = future.length;
          if (Platform.isAndroid) {
            final result = await channel
                .invokeMapMethod<String, dynamic>('replaceAlarms', {
                  'events': jsonEncode(
                    retainedScheduleEvents(
                      events,
                      now,
                    ).map((e) => e.toJson()).toList(),
                  ),
                  'revision': revision,
                  'weeklyFallbackAt': fallbackAt?.millisecondsSinceEpoch ?? 0,
                  'disabled': _disabled.toList(),
                });
            _success = (result?['scheduled'] as num?)?.toInt() ?? 0;
          }
          await _pump(updatedEvents: events);
          await refreshDiagnostics();
        });
    _queue = operation;
    return operation;
  }

  static Future<void> _pump({
    bool forceRefresh = false,
    List<ScheduleEvent>? updatedEvents,
  }) async {
    if (_pumping) {
      if (forceRefresh || updatedEvents != null) {
        await refreshCompletion(updatedEvents);
      }
      return;
    }
    _pumping = true;
    try {
      final now = DateTime.now();
      _runDueFallback(now);
      final after = _checkpoint ?? now;
      if (_events.isNotEmpty &&
          now.difference(after).inMinutes > 2 &&
          !_refreshing) {
        // Reconciliation queues scheduleAlarms itself. Awaiting it from a
        // schedule queue operation creates a Future dependency cycle.
        // Start it outside that operation's awaited chain instead.
        unawaited(reconcile());
      }
      // A large wall-clock jump is handled as one overdue batch.
      final due = selectDueEvents(
        _events.where((e) => !_disabled.contains(e.id)).toList(),
        after,
        now,
      );
      if (_events.isNotEmpty) _checkpoint = now;
      if (!Platform.isAndroid) {
        for (final event in due) {
          _showInAppPopup(event);
        }
      }
      if (Platform.isWindows) PlanCompletion.advanceWindowsReview(now);
      if (_initialized &&
          (forceRefresh ||
              updatedEvents != null ||
              _lastChecklistRefresh == null ||
              now.difference(_lastChecklistRefresh!).abs() >=
                  Duration(seconds: Platform.isWindows ? 1 : 5))) {
        await refreshCompletion(updatedEvents);
      }
      if (_events.isNotEmpty &&
          (due.isNotEmpty || now.difference(after).inSeconds >= 30)) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(
          'tta_delivery_checkpoint',
          now.millisecondsSinceEpoch,
        );
      }
      for (final event in due) {
        if (Platform.isWindows) {
          final notification = LocalNotification(
            identifier: event.isDigest ? 'tta-digest' : 'tta-current',
            title: event.title,
            body: event.body,
          );
          notification.onClick = () =>
              editRequestNotifier.value = event.toJson();
          await notification.show();
        }
      }
    } finally {
      _pumping = false;
    }
  }

  static Future<void> refreshCompletion([List<ScheduleEvent>? events]) async {
    if (!_initialized || (!Platform.isAndroid && !Platform.isWindows)) return;
    _lastChecklistRefresh = DateTime.now();
    try {
      await PlanCompletion.refresh(events);
    } catch (e) {
      _log('완료 체크 동기화 대기: $e');
    }
  }

  static void _runDueFallback(DateTime now) {
    final run = onWeeklyFallback;
    final deadline = _fallbackAt;
    final lastAttempt = _lastFallbackAttempt;
    if (run == null ||
        deadline == null ||
        deadline.isAfter(now) ||
        _runningFallback ||
        (lastAttempt != null &&
            now.difference(lastAttempt).abs() < const Duration(minutes: 1))) {
      return;
    }
    _lastFallbackAttempt = now;
    _runningFallback = true;
    unawaited(() async {
      try {
        await run();
        if (_fallbackAt == deadline) _fallbackAt = null;
      } catch (e) {
        _log('지난주 계획 복사 대기: $e');
      } finally {
        _runningFallback = false;
      }
    }());
  }

  static bool isEnabled(int id) => !_disabled.contains(id);
  static Future<void> setAlarmEnabled(int id, bool enabled) async {
    if (enabled) {
      _disabled.remove(id);
    } else {
      _disabled.add(id);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'tta_disabled_events',
      _disabled.map((id) => '$id').toList(),
    );
    if (Platform.isAndroid) {
      await channel.invokeMethod('setEnabled', {'id': id, 'enabled': enabled});
    }
    await refreshDiagnostics();
  }

  static Future<void> cancelAlarmById(int id) => setAlarmEnabled(id, false);

  static Future<void> refreshDiagnostics() async {
    if (Platform.isAndroid) {
      final status = await permissionStatus();
      _notifications = status['notifications'] as bool?;
      _exact = status['exact'] as bool?;
    }
    diagnosticsNotifier.value = NotificationRuntimeReport(
      updatedAt: DateTime.now(),
      androidNotificationPermission: _notifications,
      androidExactAlarmAllowed: _exact,
      requestedCount: _requested,
      successCount: _success,
      failedCount: _requested - _success,
      pendingCount: _events
          .where((e) => e.time.isAfter(DateTime.now()) && isEnabled(e.id))
          .length,
      logs: List.unmodifiable(_logs),
    );
  }

  static void _showInAppPopup(ScheduleEvent event) {
    final context = scheduleNavigatorKey.currentContext;
    final navigator = scheduleNavigatorKey.currentState;
    if (!event.isDigest && context != null && navigator != null) {
      if (Platform.isWindows) PlanCompletion.setWindowsReviewOpen(true);
      _popupEvent.value = event;
      final existing = _popupRoute;
      if (existing != null && existing.isActive) {
        _resetPopupTimeout(existing);
        return;
      }
      if (Platform.isWindows) unawaited(windowManager.show());
      final route = DialogRoute<void>(
        context: context,
        builder: (context) => ValueListenableBuilder(
          valueListenable: _popupEvent,
          builder: (context, current, _) {
            if (current == null) return const SizedBox.shrink();
            return Listener(
              onPointerDown: (_) => _resetPopupTimeout(_popupRoute),
              onPointerSignal: (_) => _resetPopupTimeout(_popupRoute),
              child: AlertDialog(
                title: Text(current.title),
                scrollable: true,
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(current.body),
                    PlanChecklist(
                      before: current.title == '계획 종료'
                          ? current.time.add(const Duration(milliseconds: 1))
                          : current.planStart ?? current.time,
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: _openAlarmCenter,
                    child: const Text('알림 센터'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('닫기'),
                  ),
                  TextButton(
                    onPressed: () {
                      Navigator.pop(context);
                      editRequestNotifier.value = current.toJson();
                    },
                    child: const Text('계획 수정'),
                  ),
                ],
              ),
            );
          },
        ),
      );
      _popupRoute = route;
      final focus = FocusManager.instance;
      KeyEventResult recordInteraction(KeyEvent event) {
        if (route.isCurrent) _resetPopupTimeout(route);
        return KeyEventResult.ignored;
      }

      if (Platform.isWindows) focus.addEarlyKeyEventHandler(recordInteraction);
      unawaited(navigator.push(route));
      _resetPopupTimeout(route);
      unawaited(
        route.completed.then((_) {
          if (Platform.isWindows) {
            focus.removeEarlyKeyEventHandler(recordInteraction);
          }
          if (_popupRoute != route) return;
          _popupTimeout?.cancel();
          _popupRoute = null;
          _popupEvent.value = null;
          if (!Platform.isWindows) return;
          PlanCompletion.setWindowsReviewOpen(false);
          unawaited(_pump(forceRefresh: true));
        }),
      );
      return;
    }
    final messenger = globalMessengerKey.currentState;
    if (messenger == null) return;
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text('${event.title}\n${event.body}'),
        duration: const Duration(seconds: 5),
        persist: false,
        showCloseIcon: true,
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: '계획 수정',
          onPressed: () => editRequestNotifier.value = event.toJson(),
        ),
      ),
    );
  }

  static void _resetPopupTimeout(DialogRoute<void>? route) {
    if (!Platform.isWindows || route == null) return;
    _popupTimeout?.cancel();
    _popupTimeout = Timer(const Duration(minutes: 1), () {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  static void dispose() {
    _ticker?.cancel();
    _popupTimeout?.cancel();
    if (Platform.isWindows) {
      unawaited(PlanCompletion.browser.stop());
      unawaited(PlanCompletion.stopWindows());
    }
  }
}

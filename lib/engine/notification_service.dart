import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:local_notifier/local_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'schedule_parser.dart';
import 'schedule_events.dart';

final globalMessengerKey = GlobalKey<ScaffoldMessengerState>();
final editRequestNotifier = ValueNotifier<Map<String, dynamic>?>(null);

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
  @visibleForTesting
  static void resetForTesting(DateTime checkpoint) {
    _ticker?.cancel();
    _ticker = null;
    _checkpoint = checkpoint;
    _queue = Future.value();
    _pumping = false;
    _refreshing = false;
    _generation = 0;
    _events = [];
    onReconcile = null;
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
      await localNotifier.setup(
        appName: '윤준식 스케줄러',
        shortcutPolicy: ShortcutPolicy.requireCreate,
      );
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
      await _pump();
    } catch (e) {
      _log('복귀 동기화 대기: $e');
    } finally {
      _refreshing = false;
    }
  }

  static Future<void> scheduleAlarms(List<DayPlan> plans) {
    final generation = ++_generation;
    final events = buildScheduleEvents(plans);
    final operation = _queue
        .catchError((Object e) {
          _log('$e');
        })
        .then((_) async {
          if (generation != _generation) return;
          _events = events;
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
                    events
                        .where((e) => e.time.isAfter(now))
                        .map((e) => e.toJson())
                        .toList(),
                  ),
                  'revision': currentRevision,
                  'disabled': _disabled.toList(),
                });
            _success = (result?['scheduled'] as num?)?.toInt() ?? 0;
          }
          await _pump();
          await refreshDiagnostics();
        });
    _queue = operation;
    return operation;
  }

  static Future<void> _pump() async {
    if (_pumping || _events.isEmpty) return;
    _pumping = true;
    try {
      final now = DateTime.now();
      final after = _checkpoint ?? now;
      if (now.difference(after).inMinutes > 2 && !_refreshing) {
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
      _checkpoint = now;
      if (due.isNotEmpty || now.difference(after).inSeconds >= 30) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(
          'tta_delivery_checkpoint',
          now.millisecondsSinceEpoch,
        );
      }
      for (final event in due) {
        // Native AlarmManager owns Android presentation, including foreground.
        if (Platform.isAndroid) continue;
        _showInAppPopup(event);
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

  static void dispose() {
    _ticker?.cancel();
  }
}

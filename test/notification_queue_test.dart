import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_notifier/local_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tta_scheduler/engine/notification_service.dart';
import 'package:tta_scheduler/engine/schedule_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'resume reconciliation can enqueue replacement alarms without waiting on itself',
    () async {
      SharedPreferences.setMockInitialValues({});
      NotificationService.resetForTesting(
        DateTime.now().subtract(const Duration(days: 1)),
      );
      final plans = ScheduleParser.parse('2099년 7월 10일\n09시 공부');
      var reconciles = 0;
      NotificationService.onReconcile = () async {
        reconciles++;
        await NotificationService.scheduleAlarms(plans);
      };
      await NotificationService.scheduleAlarms(
        plans,
      ).timeout(const Duration(seconds: 1));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(reconciles, 1);
      // Queue remains usable after the replacement has settled.
      await NotificationService.scheduleAlarms(
        plans,
      ).timeout(const Duration(seconds: 1));
      NotificationService.resetForTesting(DateTime.now());
    },
  );

  testWidgets(
    'an idle Windows alarm dismisses one minute after input',
    (tester) async {
      const windowChannel = MethodChannel('window_manager');
      const notificationChannel = MethodChannel('local_notifier');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        windowChannel,
        (call) async => call.method == 'isMinimized' ? false : null,
      );
      messenger.setMockMethodCallHandler(
        notificationChannel,
        (call) async => call.method == 'setup' ? true : null,
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(windowChannel, null);
        messenger.setMockMethodCallHandler(notificationChannel, null);
        NotificationService.resetForTesting(DateTime.now());
      });
      SharedPreferences.setMockInitialValues({});
      await localNotifier.setup(appName: 'Scheduler test');
      final now = DateTime.now();
      final start = DateTime(
        now.year,
        now.month,
        now.day,
        now.hour,
        now.minute,
      );
      NotificationService.resetForTesting(
        start.subtract(const Duration(milliseconds: 1)),
      );
      final time = start.toIso8601String().split('T').last.substring(0, 5);
      final plans = ScheduleParser.parse(
        '${start.year}년 ${start.month}월 ${start.day}일\n$time 테스트 일정',
      );
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: scheduleNavigatorKey,
          home: const Scaffold(body: Text('스케줄러')),
        ),
      );
      await NotificationService.scheduleAlarms(plans);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.pump(const Duration(seconds: 45));
      await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump(const Duration(seconds: 59));
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    },
    skip: !Platform.isWindows,
  );
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/engine/notification_service.dart';
import 'package:tta_scheduler/widgets/schedule_settings_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];
  var enabled = false;
  var failToggle = false;
  setUp(() {
    calls.clear();
    enabled = false;
    failToggle = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NotificationService.channel, (call) async {
          calls.add(call);
          if (call.method == 'setMonitorEnabled') {
            if (failToggle) throw PlatformException(code: 'start_rejected');
            enabled = (call.arguments as Map)['enabled'] == true;
          }
          return {
            'monitorEnabled': enabled,
            'monitorRunning': enabled,
            'monitorConnected': enabled,
            'appliedRevision': 7,
            'lastCheckedAt': 0,
            'syncError': '',
          };
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NotificationService.channel, null);
  });

  testWidgets(
    'user starts and stops the free monitor and sees actual native state',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ScheduleSettingsDialog())),
      );
      await tester.pumpAndSettle();
      expect(find.text('꺼짐 · 주기적으로 일정 확인'), findsOneWidget);
      expect(calls.where((c) => c.method == 'setMonitorEnabled'), isEmpty);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('켜짐 · 서버 변경 수신 중'), findsOneWidget);
      expect(enabled, isTrue);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(enabled, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a rejected monitor start leaves the switch off and explains retry',
    (tester) async {
      failToggle = true;
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ScheduleSettingsDialog())),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(enabled, isFalse);
      expect(find.textContaining('설정 적용을 기다리고'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

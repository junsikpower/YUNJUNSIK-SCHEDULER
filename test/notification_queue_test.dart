import 'package:flutter_test/flutter_test.dart';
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
}

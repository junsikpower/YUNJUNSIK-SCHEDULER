import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tta_scheduler/engine/emergency_pause.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    '20-minute pause persists; midnight keeps both uses in the same session',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final day = DateTime(2099, 1, 1);
      final start = DateTime(2099, 1, 1, 23, 55);
      final first = await EmergencyPause(prefs).state(day, start, start: true);
      expect(first.remaining, 1);
      expect(first.until, DateTime(2099, 1, 2, 0, 15));
      final restarted = EmergencyPause(prefs);
      final afterMidnight = DateTime(2099, 1, 2);
      expect((await restarted.state(day, afterMidnight)).until, first.until);
      await expectLater(
        restarted.state(day, afterMidnight, start: true),
        throwsStateError,
      );
      final end = first.until!;
      expect((await restarted.state(day, end)).until, isNull);
      expect((await restarted.state(day, end, start: true)).remaining, 0);
      final later = end.add(const Duration(minutes: 21));
      expect((await restarted.state(null, later)).remaining, 0);
      await expectLater(
        restarted.state(day, later, start: true),
        throwsStateError,
      );
      expect((await restarted.state(DateTime(2099, 1, 2), later)).remaining, 2);
      expect((await restarted.state(day, later)).remaining, 2);
    },
  );

  test(
    'new started section refreshes budget without cutting a running pause short',
    () async {
      SharedPreferences.setMockInitialValues({});
      final pause = EmergencyPause(await SharedPreferences.getInstance());
      final old = DateTime(2099, 1, 1);
      final next = DateTime(2099, 1, 2);
      final started = await pause.state(old, next, start: true);
      final state = await pause.state(
        next,
        next.add(const Duration(minutes: 1)),
      );
      expect(state.remaining, 2);
      expect(state.until, started.until);
    },
  );
}

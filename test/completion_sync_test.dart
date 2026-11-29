import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tta_scheduler/engine/completion_sync.dart';

const day = '2026-11-29';
String writer(String digit) => List.filled(32, digit).join();

Future<void> until(bool Function() verified) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (verified()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Completion did not synchronize');
}

void main() {
  test(
    'devices see each other’s checks and unchecks without changing the schedule',
    () async {
      final db = FakeFirebaseFirestore();
      final entries = db.collection('schedules/user_default/entries');
      await entries.doc(day).set({'updatedAt': Timestamp.now(), 'text': '일정'});
      Future<CompletionSync> device(String key) async {
        SharedPreferences.setMockInitialValues({
          'tta_completion_writer': writer(key),
        });
        final sync = CompletionSync(
          await SharedPreferences.getInstance(),
          entries,
          onChanged: () {},
        );
        addTearDown(sync.close);
        await sync.activate(day, const []);
        return sync;
      }

      final desktop = await device('a');
      final mobile = await device('b');
      await Future.wait([desktop.set(day, 1, true), mobile.set(day, 2, true)]);
      await until(
        () =>
            desktop.completed(day).length == 2 &&
            mobile.completed(day).length == 2,
      );
      await mobile.set(day, 1, false);
      await until(() => !desktop.completed(day).contains(1));
      expect(desktop.completed(day), {2});
      expect(mobile.completed(day), {2});
      final schedule = await entries.doc(day).get();
      expect(schedule.data()?['text'], '일정');
      final completion = await entries.doc(completionDocument(day)).get();
      expect(completion.data()?.containsKey('updatedAt'), isFalse);
    },
  );

  test(
    'today’s old local checks migrate without overriding an explicit cancellation',
    () async {
      final entries = FakeFirebaseFirestore().collection('entries');
      await entries.doc(completionDocument(day)).set({
        'p1_${writer('f')}': '1:0',
      });
      SharedPreferences.setMockInitialValues({});
      final changed = Completer<void>();
      final sync = CompletionSync(
        await SharedPreferences.getInstance(),
        entries,
        onChanged: () {
          if (!changed.isCompleted) changed.complete();
        },
      );
      addTearDown(sync.close);
      await sync.activate(day, [1, 2]);
      await changed.future.timeout(const Duration(seconds: 2));
      expect(sync.completed(day), {2});
      await sync.activate('2026-11-30', const []);
      expect(sync.completed('2026-11-30'), isEmpty);
    },
  );

  test(
    'locally queued checks reload after restart and send across a date change',
    () async {
      final entries = FakeFirebaseFirestore().collection('entries');
      final field = 'p7_${writer('a')}';
      SharedPreferences.setMockInitialValues({
        'tta_completion_writer': writer('a'),
        'tta_completion_sync_$day': jsonEncode({
          'fields': {field: '41:1'},
          'pending': [field],
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      final sync = CompletionSync(prefs, entries, onChanged: () {});
      addTearDown(sync.close);
      expect(sync.completed(day), {7});
      await sync.activate('2026-11-30', const []);
      final saved = await entries
          .doc(completionDocument(day))
          .snapshots()
          .firstWhere((snapshot) => snapshot.exists)
          .timeout(const Duration(seconds: 2));
      expect(saved.data(), {field: '41:1'});
      expect(sync.completed('2026-11-30'), isEmpty);
    },
  );
}

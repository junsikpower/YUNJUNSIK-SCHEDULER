import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tta_scheduler/engine/browser_focus_bridge.dart';
import 'package:tta_scheduler/engine/completion_sync.dart';
import 'package:tta_scheduler/engine/firestore_service.dart';
import 'package:tta_scheduler/engine/plan_completion.dart';
import 'package:tta_scheduler/engine/schedule_events.dart';

void main() {
  test('normalizes website addresses and keeps a supplied path and port', () {
    final site = BlockedSite.parse('HTTPS://WWW.YouTube.com/watch/');
    expect(site.address, 'youtube.com/watch');
    expect(BlockedSite.parse('https://comic.naver.com:443').port, 443);
    expect(BlockedSite.parse('comic.naver.com:443').port, 443);
    expect(() => BlockedSite.parse('C:\\chrome.exe'), throwsFormatException);
    expect(
      () => BlockedSite.parse('https://user:pass@example.com'),
      throwsFormatException,
    );
  });

  test(
    'browser receives only effective sites and can open the alarm center',
    () async {
      final bridge = BrowserFocusBridge();
      final opened = Completer<void>();
      await bridge.start(listenPort: 0, openAlarmCenter: opened.complete);
      addTearDown(bridge.stop);
      final endpoint = 'ws://127.0.0.1:${bridge.boundPort}/focus';
      await expectLater(
        WebSocket.connect(endpoint, headers: {'Origin': 'https://example.com'}),
        throwsA(isA<WebSocketException>()),
      );
      final socket = await WebSocket.connect(
        endpoint,
        headers: {'Origin': BrowserFocusBridge.origin},
      );
      addTearDown(socket.close);
      final states = StreamIterator(socket);
      addTearDown(states.cancel);
      expect(await states.moveNext(), isTrue);
      expect(jsonDecode(states.current)['sites'], isEmpty);
      bridge.update([BlockedSite.parse('comic.naver.com')]);
      expect(await states.moveNext(), isTrue);
      expect(jsonDecode(states.current)['sites'], [
        {'host': 'comic.naver.com', 'port': null, 'path': ''},
      ]);
      socket.add('openAlarmCenter');
      await opened.future;
      bridge.update([]);
      expect(await states.moveNext(), isTrue);
      expect(jsonDecode(states.current)['sites'], isEmpty);
    },
  );
  test(
    'local and remote checks update the Windows site block',
    () async {
      SharedPreferences.setMockInitialValues({
        'tta_blocked_sites': <String>['youtube.com'],
      });
      FirestoreService.useDatabaseForTests(FakeFirebaseFirestore());
      var now = DateTime(2026, 11, 29, 10);
      await PlanCompletion.startWindows(clock: () => now);
      addTearDown(() async {
        await PlanCompletion.stopWindows();
        FirestoreService.useDatabaseForTests(null);
      });
      final bridge = PlanCompletion.browser;
      await bridge.start(listenPort: 0, openAlarmCenter: () {});
      addTearDown(bridge.stop);

      await PlanCompletion.refresh([
        ScheduleEvent(
          id: 12,
          time: now.subtract(const Duration(hours: 1)),
          checkAt: now,
          title: scheduleStartTitle,
          body: '지난 계획',
          dateLabel: '',
          sourceText: '',
        ),
        ScheduleEvent(
          id: 14,
          time: DateTime(2026, 11, 29, 11),
          checkAt: DateTime(2026, 11, 29, 12),
          title: scheduleStartTitle,
          body: '마지막 계획',
          dateLabel: '',
          sourceText: '',
        ),
        ScheduleEvent(
          id: 13,
          time: DateTime(now.year, now.month, now.day + 1, 9),
          title: scheduleStartTitle,
          body: '내일 계획',
          dateLabel: '',
          sourceText: '',
        ),
      ]);
      expect(PlanCompletion.checklist.value.map((row) => row.id), [12]);
      PlanCompletion.advanceWindowsReview(
        now.subtract(const Duration(milliseconds: 1)),
      );
      await PlanCompletion.setSites([BlockedSite.parse('example.org')]);
      final socket = await WebSocket.connect(
        'ws://127.0.0.1:${bridge.boundPort}/focus',
        headers: {'Origin': BrowserFocusBridge.origin},
      );
      addTearDown(socket.close);
      final states = StreamIterator(socket);
      addTearDown(states.cancel);
      expect(await states.moveNext(), isTrue);
      expect(jsonDecode(states.current)['sites'], isEmpty);
      PlanCompletion.advanceWindowsReview(now);
      await PlanCompletion.refresh();
      expect(await states.moveNext(), isTrue);
      expect(jsonDecode(states.current)['sites'].single['host'], 'youtube.com');
      // A center/programmatic write cannot complete the plan.
      await PlanCompletion.setCompleted(12, true, reviewAt: now);
      expect(PlanCompletion.checklist.value.single.done, isFalse);
      PlanCompletion.setWindowsReviewOpen(true);
      expect(await states.moveNext(), isTrue);
      expect(jsonDecode(states.current)['sites'], isEmpty);
      await PlanCompletion.refresh();
      expect(PlanCompletion.checklist.value.single.done, isFalse);
      PlanCompletion.setWindowsReviewOpen(false);
      await PlanCompletion.refresh();
      expect(await states.moveNext(), isTrue);
      expect(jsonDecode(states.current)['sites'], isNotEmpty);

      final remote = FirestoreService.scheduleEntries.doc(
        completionDocument(completionDay(now)),
      );
      final phoneField = 'p12_${List.filled(32, 'f').join()}';
      await remote.set({phoneField: '1:1'});
      expect(
        await states.moveNext().timeout(const Duration(seconds: 2)),
        isTrue,
      );
      expect(jsonDecode(states.current)['sites'], isEmpty);
      await remote.set({phoneField: '2:0'});
      expect(
        await states.moveNext().timeout(const Duration(seconds: 2)),
        isTrue,
      );
      expect(jsonDecode(states.current)['sites'], isNotEmpty);
      PlanCompletion.setWindowsReviewOpen(true);
      await PlanCompletion.setCompleted(12, true, reviewAt: now);
      PlanCompletion.setWindowsReviewOpen(false);
      expect(PlanCompletion.checklist.value.single.done, isTrue);
      expect(await states.moveNext(), isTrue);
      expect(jsonDecode(states.current)['sites'], isEmpty);
      now = DateTime(2026, 11, 29, 12);
      PlanCompletion.setWindowsReviewOpen(true);
      await PlanCompletion.refresh();
      expect(await states.moveNext(), isTrue);
      expect(jsonDecode(states.current)['sites'].single['host'], 'example.org');
      expect(jsonDecode(states.current)['overnight'], isTrue);
      await PlanCompletion.setCompleted(14, true, reviewAt: now);
      expect(PlanCompletion.checklist.value.every((r) => r.done), isTrue);
      PlanCompletion.setWindowsReviewOpen(false);
      await PlanCompletion.setSites([]);
      now = DateTime(2026, 11, 30, 8, 29, 59);
      await PlanCompletion.refresh();
      final probe = await WebSocket.connect(
        'ws://127.0.0.1:${bridge.boundPort}/focus',
        headers: {'Origin': BrowserFocusBridge.origin},
      );
      expect(
        jsonDecode(await probe.first)['sites'].single['host'],
        'example.org',
      );
      await probe.close();
      now = DateTime(2026, 11, 30, 8, 30);
      await PlanCompletion.refresh();
      expect(await states.moveNext(), isTrue);
      expect(jsonDecode(states.current)['sites'], isEmpty);
    },
    skip: !Platform.isWindows,
  );
}

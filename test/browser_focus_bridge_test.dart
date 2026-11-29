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
      SharedPreferences.setMockInitialValues({});
      FirestoreService.useDatabaseForTests(FakeFirebaseFirestore());
      await PlanCompletion.startWindows();
      addTearDown(() async {
        await PlanCompletion.stopWindows();
        FirestoreService.useDatabaseForTests(null);
      });
      final bridge = PlanCompletion.browser;
      await bridge.start(listenPort: 0, openAlarmCenter: () {});
      addTearDown(bridge.stop);
      final now = DateTime.now();
      await PlanCompletion.refresh([
        ScheduleEvent(
          id: 12,
          time: now,
          title: scheduleStartTitle,
          body: '지난 계획',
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
      await PlanCompletion.setSites([BlockedSite.parse('youtube.com')]);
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
      expect(jsonDecode(states.current)['sites'], isNotEmpty);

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
      await PlanCompletion.setCompleted(12, true);
      expect(PlanCompletion.checklist.value.single.done, isTrue);
      expect(await states.moveNext(), isTrue);
      expect(jsonDecode(states.current)['sites'], isEmpty);
    },
    skip: !Platform.isWindows,
  );
}

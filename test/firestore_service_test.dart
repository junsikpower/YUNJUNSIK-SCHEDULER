import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tta_scheduler/engine/firestore_service.dart';

void main() {
  late FakeFirebaseFirestore db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = FakeFirebaseFirestore();
    FirestoreService.useDatabaseForTests(db);
  });
  tearDown(() => FirestoreService.useDatabaseForTests(null));
  test('adopting a remote version clears stale dirty recovery', () async {
    await FirestoreService.saveEditorDraft('이전 로컬 초안', [], 0);
    await FirestoreService.cacheRemoteDraft('선택한 원격 원문', [], 1);
    final data = await FirestoreService.loadLastDraft();
    expect(data!['text'], '선택한 원격 원문');
    expect(data['isDirty'], isNot(true));
  });
  test(
    'revision guard retains remote content and conflicting local draft',
    () async {
      final revision = await FirestoreService.saveScheduleText(
        docId: '2026-10-30',
        text: '저장한 원문',
      );
      expect(revision, 1);
      await expectLater(
        FirestoreService.saveScheduleText(
          docId: '2026-10-30',
          text: '충돌한 내 초안',
          expectedRevision: 0,
        ),
        throwsA(isA<ScheduleConflict>()),
      );
      expect((await FirestoreService.loadLatestSaved())!['text'], '저장한 원문');
      final draft = await FirestoreService.loadLastDraft();
      expect(draft!['text'], '충돌한 내 초안');
      expect(draft['isDirty'], true);
    },
  );
  test(
    'large document and archives round trip through immutable chunks',
    () async {
      final text = '기록😀 한글 원문\n' * 30000;
      final archives = [
        {'title': '보관 기록', 'content': '2026년 10월 29일\n```메모 원문```'},
      ];
      await FirestoreService.saveScheduleText(
        docId: '2026-10-30',
        text: text,
        archives: archives,
      );
      final entry = await db
          .doc('schedules/user_default/entries/2026-10-30')
          .get();
      expect(entry.data()!['storageFormat'], 'chunks-v1');
      expect(entry.data()!['chunkCount'], greaterThan(1));
      final read = await FirestoreService.loadLatestSaved();
      expect(read!['text'], text);
      expect(read['archives'], archives);
    },
  );
  test('legacy snapshots and memo archives still load', () async {
    await db.doc('schedules/user_default/entries/2026-10-30').set({
      'text': '기존 에디터 원문',
      'archives': [
        {'title': '옛 기록', 'content': '메모'},
      ],
      'updatedAt': Timestamp.fromDate(DateTime(2026, 10, 30)),
    });
    final data = await FirestoreService.loadLatestSaved();
    expect(data!['text'], '기존 에디터 원문');
    expect(data['revision'], 0);
    expect(data['archives'], [
      {'title': '옛 기록', 'content': '메모'},
    ]);
  });

  test(
    'weekly fallback waits, respects a draft, and writes only once',
    () async {
      const text = '2026년 11월 21일\n08시 운동\n\n2026년 11월 27일\n18시~19시 공부';
      await FirestoreService.saveScheduleText(docId: '2026-11-27', text: text);
      expect(
        await FirestoreService.applyWeeklyFallback(
          at: DateTime(2026, 11, 27, 18, 59),
        ),
        isFalse,
      );
      final deadline = DateTime(2026, 11, 27, 19);
      await expectLater(
        FirestoreService.applyWeeklyFallback(
          at: deadline,
          activeDraft: '$text\n\n2026년 11월 28일\n09시 가족 약속',
        ),
        throwsStateError,
      );
      await FirestoreService.saveEditorDraft('$text\n확인할 메모', [], 1);
      expect(await FirestoreService.applyWeeklyFallback(at: deadline), isTrue);
      expect(await FirestoreService.applyWeeklyFallback(at: deadline), isFalse);
      final remote = (await FirestoreService.loadLatestSaved())!;
      expect(remote['text'], contains('2026년 11월 28일 계획\n08시 운동'));
      expect(remote['revision'], 2);
      final draft = (await FirestoreService.loadLastDraft())!;
      expect(draft['text'], '$text\n확인할 메모');
      expect(draft['isDirty'], isTrue);
    },
  );
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'windows_firestore_writer.dart';
import 'schedule_parser.dart';
import 'schedule_events.dart';
import 'document_payload.dart';
import 'weekly_fallback.dart';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Firebase Firestore 서비스
/// - 에디터의 텍스트와 아카이브를 클라우드에 저장하고 불러오는 역할
/// - 인터넷이 없을 때는 로컬(shared_preferences)에 임시 저장
class ScheduleConflict implements Exception {
  final int revision;
  ScheduleConflict(this.revision);
  @override
  String toString() => '다른 기기에서 저장한 변경을 먼저 확인해주세요.';
}

class FirestoreService {
  // Firestore 인스턴스 (구글 클라우드 DB 접속 객체)
  static FirebaseFirestore? _testDatabase;
  static FirebaseFirestore get _db =>
      _testDatabase ?? FirebaseFirestore.instance;
  @visibleForTesting
  static void useDatabaseForTests(FirebaseFirestore? database) {
    _testDatabase = database;
  }

  // 문서 경로: schedules > (사용자ID) > entries
  // 지금은 단일 사용자로 "user_default" 로 고정 (추후 로그인 연동 시 변경)
  static const String _userId = 'user_default';
  static const String _localKey = 'tta_draft_text'; // 로컬 임시저장 키

  static CollectionReference<Map<String, dynamic>> get scheduleEntries =>
      _db.collection('schedules').doc(_userId).collection('entries');

  // ─── 텍스트 전체를 Firestore에 저장 ───────────────────────────────
  // docId: 날짜 문자열 (예: "2026-04-11") 또는 커스텀 ID
  static Future<int> saveScheduleText({
    required String docId,
    required String text,
    int expectedRevision = 0,
    List<Map<String, String>> archives = const [],
    bool updateLocalDraft = true,
  }) async {
    try {
      final root = _db.collection('schedules').doc(_userId);
      final compiledText = [
        text,
        ...archives.map((a) => a['content'] ?? ''),
      ].join('\n\n');
      final now = DateTime.now();
      final fallback = WeeklyFallback.next(text, archives, now);
      final alarms = retainedScheduleEvents(
        buildScheduleEvents(ScheduleParser.parse(compiledText)),
        now,
      ).map((e) => e.toJson()).toList();
      final payload = jsonEncode({
        'text': text,
        'archives': archives,
        'alarmEvents': alarms,
      });
      final chunked = utf8.encode(payload).length > 500000;
      final hash = payloadHash(payload);
      final chunks = chunked ? splitPayload(payload) : <String>[];
      final windowsRest = Platform.isWindows && _testDatabase == null;
      final entryFields = <String, dynamic>{
        'text': chunked ? '' : text,
        'archives': chunked ? <Map<String, String>>[] : archives,
        'alarmEvents': chunked ? <Map<String, dynamic>>[] : alarms,
        'alarmSchema': 2,
        'weeklyFallbackAt': fallback?.deadline.millisecondsSinceEpoch ?? 0,
        'storageFormat': chunked ? 'chunks-v1' : 'inline-v1',
        'payloadHash': hash,
        'chunkCount': chunks.length,
      };
      // Immutable, content-addressed chunks are uploaded before the manifest.
      // A failed save leaves the previous manifest and its chunks readable.
      for (var start = 0; !windowsRest && start < chunks.length; start += 400) {
        final batch = _db.batch();
        for (var i = start; i < chunks.length && i < start + 400; i++) {
          batch.set(
            root
                .collection('entries')
                .doc(docId)
                .collection('payloadChunks')
                .doc('$hash-$i'),
            {'hash': hash, 'index': i, 'content': chunks[i]},
          );
        }
        await batch.commit();
      }
      final revision = windowsRest
          ? await WindowsFirestoreWriter(
              Firebase.app().options.projectId,
              Firebase.app().options.apiKey,
              idToken: () async =>
                  FirebaseAuth.instance.currentUser?.getIdToken(),
            ).save(
              userId: _userId,
              docId: docId,
              expectedRevision: expectedRevision,
              entry: entryFields,
              chunks: chunks,
              hash: hash,
            )
          : await _db.runTransaction<int>((transaction) async {
              final state = await transaction.get(root);
              final current =
                  (state.data()?['currentRevision'] as num?)?.toInt() ?? 0;
              if (current != expectedRevision) throw ScheduleConflict(current);
              final next = current + 1;
              transaction.set(root.collection('entries').doc(docId), {
                ...entryFields,
                'updatedAt': FieldValue.serverTimestamp(),
                'revision': next,
              }, SetOptions(merge: true));
              transaction.set(root, {
                'currentRevision': next,
                'currentEntryId': docId,
              }, SetOptions(merge: true));
              return next;
            });
      if (updateLocalDraft) await cacheRemoteDraft(text, archives, revision);
      return revision;
    } catch (e) {
      // 인터넷 오류가 나도 최소한 로컬에는 저장
      if (updateLocalDraft) {
        await saveEditorDraft(text, archives, expectedRevision);
      }
      if (e is RevisionMismatch) throw ScheduleConflict(e.revision);
      rethrow; // 에러를 상위로 전달 (UI에서 처리)
    }
  }

  static Future<bool> applyWeeklyFallback({
    DateTime? at,
    String? activeDraft,
  }) async {
    final now = at ?? DateTime.now();
    final query = await _db
        .collection('schedules')
        .doc(_userId)
        .collection('entries')
        .orderBy('updatedAt', descending: true)
        .limit(1)
        .get(const GetOptions(source: Source.server));
    if (query.docs.isEmpty) return false;
    final data = await _readDocument(query.docs.first);
    final archives = safeParseArchives(data['archives']);
    final copy = WeeklyFallback.next(data['text'] as String, archives, now);
    if (copy == null || copy.deadline.isAfter(now)) return false;

    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final draft =
        activeDraft ??
        (prefs.getBool('tta_editor_dirty') == true
            ? prefs.getString(_localKey)
            : null);
    if (draft != null && WeeklyFallback.containsPlan(draft, copy.target, now)) {
      throw StateError('새 계획 초안 저장 대기');
    }
    await saveScheduleText(
      docId: _todayDocId(now),
      text: copy.text,
      archives: archives,
      expectedRevision: data['revision'] as int,
      updateLocalDraft: false,
    );
    return true;
  }

  // ─── 오늘 날짜 문서를 Firestore에서 불러오기 ────────────────────
  static Future<Map<String, dynamic>?> loadTodayText() async {
    final today = _todayDocId();
    return loadScheduleText(docId: today);
  }

  // ─── 특정 날짜 문서를 Firestore에서 불러오기 ────────────────────
  static Future<Map<String, dynamic>?> loadScheduleText({
    required String docId,
  }) async {
    try {
      final snapshot = await _db
          .collection('schedules')
          .doc(_userId)
          .collection('entries')
          .doc(docId)
          .get();

      if (snapshot.exists) {
        return _readDocument(snapshot);
      }
      return null;
    } catch (e) {
      // 인터넷 오류 시 로컬 캐시에서 불러오기
      return _loadLocal();
    }
  }

  static Future<Map<String, dynamic>> _readDocument(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) async {
    final data = snapshot.data() ?? {};
    if (data['storageFormat'] != 'chunks-v1') return _formatDocData(data);
    final hash = data['payloadHash'] as String;
    final result = await snapshot.reference
        .collection('payloadChunks')
        .where('hash', isEqualTo: hash)
        .get();
    final parts = result.docs.map((d) => d.data()).toList()
      ..sort((a, b) => (a['index'] as num).compareTo(b['index'] as num));
    if (parts.length != data['chunkCount']) {
      throw const FormatException('원문 조각을 모두 불러올 수 없습니다.');
    }
    final payload = decodePayload(
      parts.map((p) => p['content'] as String).toList(),
      hash,
    );
    return _formatDocData({...data, ...payload});
  }

  static Map<String, dynamic> _formatDocData(Map<String, dynamic>? data) {
    if (data == null) return {'text': '', 'archives': <Map<String, String>>[]};

    return {
      'text': data['text'] as String? ?? '',
      'revision': (data['revision'] as num?)?.toInt() ?? 0,
      'archives': safeParseArchives(data['archives']),
    };
  }

  // ─── 아카이브 런타임 타입 안전 변환 ────────────────────────
  static List<Map<String, String>> safeParseArchives(dynamic rawArchives) {
    final List<Map<String, String>> typedArchives = [];
    if (rawArchives is List) {
      for (var item in rawArchives) {
        if (item is Map) {
          typedArchives.add({
            'title': item['title']?.toString() ?? '',
            'content': item['content']?.toString() ?? '',
          });
        }
      }
    }
    return typedArchives;
  }

  // ─── 실시간 스트림: 문서가 변경될 때마다 자동으로 알림 ───────────
  // (나중에 같은 기기에서 실시간 동기화할 때 사용)
  static Stream<Map<String, dynamic>?> watchTodayText() {
    return _db
        .collection('schedules')
        .doc(_userId)
        .collection('entries')
        .orderBy('updatedAt', descending: true)
        .limit(1)
        .snapshots()
        .asyncMap(
          (snap) async =>
              snap.docs.isEmpty ? null : await _readDocument(snap.docs.first),
        );
  }

  // ─── 인메모리 활성 텍스트 동기화 스트림 ──────────────────────────────
  static Map<String, dynamic> _latestActiveData = {
    'text': '',
    'archives': <Map<String, String>>[],
  };
  static final StreamController<Map<String, dynamic>?> _activeDataController =
      StreamController<Map<String, dynamic>?>.broadcast();

  static Map<String, dynamic> get latestActiveData => _latestActiveData;

  static Stream<Map<String, dynamic>?> watchActiveData() =>
      _activeDataController.stream;

  static void updateActiveData(
    String text, [
    List<Map<String, String>> archives = const [],
  ]) {
    _latestActiveData = {'text': text, 'archives': archives};
    _activeDataController.add(_latestActiveData);
  }

  // ─── 오늘 날짜 ID 생성 (예: "2026-04-11") ────────────────────
  static String _todayDocId([DateTime? date]) {
    final now = date ?? DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  // ─── 로컬 임시 저장 ──────────────────────────────────────────
  static Future<void> _saveLocal(
    String text, [
    List<Map<String, String>> archives = const [],
  ]) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_localKey, text);

    // JSON 직렬화로 아카이브 저장
    final encodedArchives = jsonEncode(archives);
    await prefs.setString('${_localKey}_archives', encodedArchives);
  }

  // ─── 로컬에서 불러오기 ──────────────────────────────────────
  static Future<Map<String, dynamic>?> _loadLocal() async {
    final prefs = await SharedPreferences.getInstance();
    final text = prefs.getString(_localKey);
    final encodedArchives = prefs.getString('${_localKey}_archives');

    List<Map<String, String>> typedArchives = [];
    if (encodedArchives != null) {
      try {
        final decoded = jsonDecode(encodedArchives) as List;
        for (var item in decoded) {
          if (item is Map) {
            typedArchives.add({
              'title': item['title']?.toString() ?? '',
              'content': item['content']?.toString() ?? '',
            });
          }
        }
      } catch (_) {}
    }

    if (text == null && typedArchives.isEmpty) return null;

    return {'text': text ?? '', 'archives': typedArchives};
  }

  // ─── 드래프트(임시저장) 로컬에만 조용히 저장 ─────────────────────
  static Future<void> saveDraft(String text) async {
    // 로컬에만 조용히 저장할 때는 기존 아카이브를 유지하기 위해 로컬의 아카이브를 가져와서 덮어씀
    final localData = await _loadLocal();
    final archives = safeParseArchives(localData?['archives']);
    await _saveLocal(text, archives);
    updateActiveData(text, archives); // 로컬 저장 시 활성 텍스트도 실시간 갱신
  }

  // ─── 앱 시작 시 마지막으로 작성하던 내용 복원 ──────────────────
  static Future<Map<String, dynamic>?> loadLastDraft() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('tta_editor_dirty') == true) {
      final local = await _loadLocal();
      if (local != null) {
        return {
          ...local,
          'isDirty': true,
          'revision': prefs.getInt('tta_revision') ?? 0,
        };
      }
    }
    return await loadLatestSaved() ?? await _loadLocal();
  }

  static Future<void> saveEditorDraft(
    String text,
    List<Map<String, String>> archives,
    int revision,
  ) async {
    await _saveLocal(text, archives);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('tta_revision', revision);
    await prefs.setBool('tta_editor_dirty', true);
  }

  static Future<void> cacheRemoteDraft(
    String text,
    List<Map<String, String>> archives,
    int revision,
  ) async {
    await _saveLocal(text, archives);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('tta_revision', revision);
    await prefs.setBool('tta_editor_dirty', false);
  }

  static Future<Map<String, dynamic>?> loadLatestSaved() async {
    try {
      // 1. Firestore의 entries 서브컬렉션에서 가장 최근에 업데이트된 문서 1개 가져오기
      final query = await _db
          .collection('schedules')
          .doc(_userId)
          .collection('entries')
          .orderBy('updatedAt', descending: true)
          .limit(1)
          .get();

      if (query.docs.isNotEmpty) {
        final data = await _readDocument(query.docs.first);
        _latestActiveData = data;
        return data;
      }
    } catch (_) {
      // 네트워크 에러 등 발생 시 로컬 캐시 폴백
    }

    return null;
  }
  // ══════════════════════════════════════════════════════════════════
  // 상용구(Auto Plan) 전용 API
  // ── 접근 경로: schedules/user_default (부모 문서 직결)
  // ── 하위 entries 컬렉션과 완전히 분리된 전역 설정(Global Settings) 계층
  // ══════════════════════════════════════════════════════════════════

  // SharedPreferences 캐시 키 및 Dirty 플래그 키 (상수 선언)
  static const String _autoPlansKey = 'auto_plans_cache';
  static const String _autoPlansIsDirty =
      'auto_plans_is_dirty'; // 앱 레벨 상태 제어기 (서버 미전송 여부)

  // ─── 상용구 목록 불러오기 ────────────────────────────────────────────
  // 1. Firestore 부모 문서에서 auto_plans 필드 Fetch
  // 2. 실패 시 로컬 캐시 폴백
  // 3. isDirty == true 이면 로컬 내용을 서버로 역방향 Push 후 플래그 해제
  static Future<List<String>> fetchAutoPlans() async {
    final prefs = await SharedPreferences.getInstance();
    final isDirty = prefs.getBool(_autoPlansIsDirty) ?? false;

    // [역방향 Push 분기] 오프라인 중 수정 내역이 남아있으면 서버를 덮어씀
    if (isDirty) {
      final localCache = prefs.getStringList(_autoPlansKey) ?? [];
      try {
        // 로컬 최신본을 통째로 서버 부모 문서에 Push (set merge)
        await _db.collection('schedules').doc(_userId).set({
          'auto_plans': localCache,
          'auto_plans_updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        // 성공 시 isDirty 해제
        await prefs.setBool(_autoPlansIsDirty, false);
        return localCache;
      } catch (_) {
        // 여전히 오프라인: 로컬 캐시를 그대로 반환하고 플래그 유지
        return localCache;
      }
    }

    // [정상 Fetch] Dirty 없으면 서버에서 최신 배열 내려받기
    try {
      final doc = await _db.collection('schedules').doc(_userId).get();
      final rawList = doc.data()?['auto_plans'];
      final plans = (rawList is List)
          ? rawList.map((e) => e.toString()).toList()
          : <String>[];
      // 서버 fetch 성공 시 로컬 캐시도 동기화
      await prefs.setStringList(_autoPlansKey, plans);
      return plans;
    } catch (_) {
      // 오프라인: 로컬 캐시 폴백 (Firestore 내장 캐시와 역할 분리 – 여기선 앱 레벨 복원)
      return prefs.getStringList(_autoPlansKey) ?? [];
    }
  }

  // ─── 상용구 하나 추가 (arrayUnion 델타 연산) ──────────────────────────
  // 전체 배열 덮어쓰기 없이 원소 하나만 서버 배열에 원자적으로 삽입 → 다중 기기 충돌 방지
  static Future<void> addAutoPlan(String plan) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      await _db.collection('schedules').doc(_userId).set({
        'auto_plans': FieldValue.arrayUnion([plan]),
        'auto_plans_updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      // 서버 저장 성공 시 로컬 캐시에도 반영
      final local = prefs.getStringList(_autoPlansKey) ?? [];
      if (!local.contains(plan)) local.add(plan);
      await prefs.setStringList(_autoPlansKey, local);
    } catch (_) {
      // 오프라인: 로컬 캐시에 임시 반영 후 isDirty 플래그 세팅
      final local = prefs.getStringList(_autoPlansKey) ?? [];
      if (!local.contains(plan)) local.add(plan);
      await prefs.setStringList(_autoPlansKey, local);
      await prefs.setBool(_autoPlansIsDirty, true);
    }
  }

  // ─── 상용구 하나 삭제 (arrayRemove 델타 연산) ──────────────────────────
  // 전체 배열 덮어쓰기 없이 대상 원소만 서버 배열에서 원자적으로 제거 → 다중 기기 충돌 방지
  static Future<void> removeAutoPlan(String plan) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      await _db.collection('schedules').doc(_userId).set({
        'auto_plans': FieldValue.arrayRemove([plan]),
        'auto_plans_updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      // 서버 삭제 성공 시 로컬 캐시에도 반영
      final local = prefs.getStringList(_autoPlansKey) ?? [];
      local.remove(plan);
      await prefs.setStringList(_autoPlansKey, local);
    } catch (_) {
      // 오프라인: 로컬 캐시에서 임시 제거 후 isDirty 플래그 세팅
      final local = prefs.getStringList(_autoPlansKey) ?? [];
      local.remove(plan);
      await prefs.setStringList(_autoPlansKey, local);
      await prefs.setBool(_autoPlansIsDirty, true);
    }
  }
}

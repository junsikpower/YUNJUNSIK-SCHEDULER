import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart'; // 상용구 영속성 저장소
import '../theme/app_colors.dart';
import '../widgets/tta_text_painter.dart';
import '../widgets/virtual_document_editor.dart';
import '../widgets/planner_button.dart';
import '../engine/firestore_service.dart';
import '../engine/archive_insertion.dart';
import '../widgets/planner_brand.dart';
import '../widgets/notebook_heading.dart';
import '../widgets/schedule_settings_dialog.dart';
import '../engine/notification_service.dart';

/// 메인 에디터 화면
/// - 왼쪽: 사용자가 줄글을 자유롭게 타이핑하는 입력창
/// - 오른쪽 (데스크톱): 실시간으로 시각화된 결과 미리보기 (노란박스, 날짜 굵게)
class HomeScreen extends StatefulWidget {
  final bool preview;
  final String initialText;
  final List<Map<String, String>> initialArchives;
  const HomeScreen({
    super.key,
    this.preview = false,
    this.initialText = '',
    this.initialArchives = const [],
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController =
      ScrollController(); // 💡 에디터 스크롤 제어를 위한 컨트롤러
  StreamSubscription<Map<String, dynamic>?>? _todayTextSub;
  String _currentText = '';
  List<Map<String, String>> _archives = []; // 💡 보관된 내부 섹션 목록
  bool _isSaving = false; // 저장 중 여부
  bool _saveAgain = false;
  bool _isRestoringArchive = false;
  bool _isLoading = true; // 불러오는 중 여부
  bool _hasSelection = false; // 💡 텍스트가 드래그(선택) 되었는지 여부
  Timer? _previewDebounce;
  String _previewText = '';
  bool _isDirty = false;
  bool _applyingRemote = false;
  String _lastSyncedText = '';
  Map<String, dynamic>? _pendingRemote;
  String? _lastSubmittedText;
  bool _wasComposing = false;
  int _revision = 0;
  int _appliedCloudRevision = -1;
  bool _wholeDocumentMode = false;
  bool _editorFocused = false;
  bool _mobileEditing = false;
  bool _keyboardWasVisible = false;
  Duration? _lastEditorTap;
  Object? _lastTapSection;
  Offset _tapPosition = Offset.zero;
  Offset? _lastTapPosition;
  Duration _tapTime = Duration.zero;

  void _onMobileEditorTap(Object section) {
    if (_mobileEditing) return;
    final previous = _lastEditorTap;
    final doubleTap =
        previous != null &&
        _tapTime - previous < const Duration(milliseconds: 350) &&
        identical(_lastTapSection, section) &&
        (_tapPosition - _lastTapPosition!).distance < 40;
    _lastEditorTap = _tapTime;
    _lastTapSection = section;
    _lastTapPosition = _tapPosition;
    if (!doubleTap) return;
    setState(() => _mobileEditing = true);
    _lastEditorTap = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _mobileEditing && _editorFocused) {
        SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      }
    });
  }

  final _searchController = TextEditingController();

  // 자동 계획 입력 섹션: 커서 위치에 바로 주입될 상용구(Snippet) 데이터 리스트
  // final 제거 → 런타임 동적 추가 및 SharedPreferences 영속화 지원
  List<String> _autoPlans = [
    '월요일 (귀가 벽서기 직후): [맨몸 근력 운동 15분]/[유산소 줄넘기 15분]',
    '수요일 (귀가 벽서기 직후): [유산소 줄넘기 15분]',
    '목요일 (귀가 벽서기 직후): [맨몸 근력 운동 15분]',
    '토요일 (귀가 벽서기 직후): [맨몸 근력 운동 15분]',
  ];

  // 자동 계획 섹션의 펼침/닫힘 상태 (false = 접힌 상태)
  bool _isSnippetExpanded = false;

  // 삭제 모드 상태: true이면 칩 탭 시 삭제 확인 모달을 먼저 표시
  bool _isDeleteMode = false;

  // 처음 실행 시 보여줄 안내 예시 텍스트
  static const String _placeholderText =
      '2026년 4월 9일 계획\n'
      '09시 기상\n'
      '10시 30분~13시 형이상학 수업\n'
      '```\n'
      '수업 준비물: 교재, 필기도구\n'
      '```\n'
      '23시 30분~01시 30분 휴식';

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onEditorChanged);
    if (widget.preview) {
      _applyingRemote = true;
      _controller.text = widget.initialText;
      _applyingRemote = false;
      _previewText = widget.initialText;
      _archives = widget.initialArchives
          .map((a) => Map<String, String>.from(a))
          .toList();
      _isLoading = false;
      return;
    }
    editRequestNotifier.addListener(_openRequestedPlan);
    NotificationService.onWeeklyFallback = () =>
        FirestoreService.applyWeeklyFallback(
          activeDraft: _isDirty ? _controller.text : null,
        );
    NotificationService.onReconcile = () async {
      final data = await FirestoreService.loadLatestSaved();
      if (data == null) return;
      if (((data['revision'] as num?)?.toInt() ?? 0) <
          NotificationService.currentRevision) {
        return;
      }
      NotificationService.currentRevision =
          (data['revision'] as num?)?.toInt() ?? 0;
      final archives = FirestoreService.safeParseArchives(data['archives']);
      await NotificationService.scheduleDocument(
        data['text'] as String? ?? '',
        archives,
      );
    };
    WidgetsBinding.instance.addPostFrameCallback((_) => _openRequestedPlan());
    // 앱 시작 시 이전에 저장한 내용 자동 불러오기
    _loadSavedText();
    _startCloudSyncForAlarms();
    // SharedPreferences에서 사용자가 저장한 상용구 목록 복원
    _loadAutoPlans();
  }

  void _onEditorChanged() {
    final value = _controller.value;
    final selected = value.selection.isValid && !value.selection.isCollapsed;
    if (selected != _hasSelection) setState(() => _hasSelection = selected);
    final composing = !value.composing.isCollapsed;
    final compositionEnded = _wasComposing && !composing;
    _wasComposing = composing;
    if (value.text == _currentText && !compositionEnded) return;
    _currentText = value.text;
    if (!_applyingRemote) _isDirty = _currentText != _lastSyncedText;
    _previewDebounce?.cancel();
    _previewDebounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || !_controller.value.composing.isCollapsed) return;
      setState(() => _previewText = _currentText);
      FirestoreService.updateActiveData(_currentText, _archives);
      if (_isDirty && !widget.preview) {
        unawaited(
          FirestoreService.saveEditorDraft(_currentText, _archives, _revision),
        );
      }
    });
  }

  void _openRequestedPlan() {
    if (!mounted || _isLoading) return;
    final request = editRequestNotifier.value;
    if (request == null) return;
    final source = request['sourceText'] as String? ?? '';
    final date = request['dateLabel'] as String? ?? '';
    var start = date.isEmpty ? 0 : _controller.text.indexOf(date);
    if (start < 0) start = 0;
    final at = source.isEmpty ? start : _controller.text.indexOf(source, start);
    _controller.selection = TextSelection(
      baseOffset: at < 0 ? start : at,
      extentOffset: at < 0 ? start : at + source.length,
    );
    _focusNode.requestFocus();
    editRequestNotifier.value = null;
  }

  Future<void> _showSearchResults() async {
    final query = _searchController.text.toLowerCase();
    if (query.isEmpty) return;
    final text = _controller.text;
    final normalized = text.toLowerCase();
    final results = <Map<String, dynamic>>[];
    var at = normalized.indexOf(query);
    while (at >= 0) {
      results.add({
        'label': '본문 ${results.length + 1}번째 결과',
        'offset': at,
        'preview': text
            .substring(at, (at + 90).clamp(0, text.length))
            .split('\n')
            .first,
      });
      at = normalized.indexOf(query, at + query.length);
    }
    for (final archive in _archives) {
      if ((archive['content'] ?? '').toLowerCase().contains(query)) {
        results.add({
          'label': "보관: ${archive['title']}",
          'archive': archive,
          'preview': archive['content'],
        });
      }
    }
    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('전체 기록 검색 · ${results.length}개'),
        content: SizedBox(
          width: 500,
          height: 360,
          child: results.isEmpty
              ? const Text('검색 결과가 없어요')
              : ListView.builder(
                  itemCount: results.length,
                  itemBuilder: (_, i) => ListTile(
                    title: Text(results[i]['label'] as String),
                    subtitle: Text(
                      results[i]['preview'] as String? ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.pop(ctx, results[i]),
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('닫기'),
          ),
        ],
      ),
    );
    if (!mounted || selected == null) return;
    if (selected['offset'] != null) {
      final offset = selected['offset'] as int;
      _controller.selection = TextSelection(
        baseOffset: offset,
        extentOffset: offset + query.length,
      );
      _focusNode.requestFocus();
    } else {
      final archive = selected['archive'] as Map<String, String>;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(archive['title'] ?? '보관 기록'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: SelectableText(archive['content'] ?? ''),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('닫기'),
            ),
          ],
        ),
      );
    }
  }

  void _findNext() {
    final query = _searchController.text;
    if (query.isEmpty) return;
    final text = _controller.text;
    final from = _controller.selection.isValid ? _controller.selection.end : 0;
    var at = text.toLowerCase().indexOf(query.toLowerCase(), from);
    if (at < 0) at = text.toLowerCase().indexOf(query.toLowerCase());
    if (at >= 0) {
      _controller.selection = TextSelection(
        baseOffset: at,
        extentOffset: at + query.length,
      );
      _focusNode.requestFocus();
    } else {
      final matches = _archives
          .where(
            (a) => (a['content'] ?? '').toLowerCase().contains(
              query.toLowerCase(),
            ),
          )
          .toList();
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(matches.isEmpty ? '검색 결과가 없어요' : '보관 기록 검색 결과'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: SelectableText(
                matches
                    .map((a) => "${a['title']}\n${a['content']}")
                    .join('\n\n'),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('닫기'),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _restoreDraftHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final keys =
        prefs.getKeys().where((key) => key.startsWith('tta_conflict_')).toList()
          ..sort((a, b) => b.compareTo(a));
    if (!mounted) return;
    final selected = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('동시 수정 때 보호한 초안'),
        content: SizedBox(
          width: 480,
          height: 300,
          child: keys.isEmpty
              ? const Text(
                  '아직 보호한 초안이 없어요.\n\nPC와 휴대폰에서 동시에 수정한 내용이 충돌할 때, 덮어쓰지 않고 이곳에 보관해요. 일반적인 저장 이력과 과거 계획 보관함은 각각 별개예요.',
                )
              : ListView.builder(
                  itemCount: keys.length,
                  itemBuilder: (_, i) => ListTile(
                    title: Text(
                      keys[i].contains('_remote_') ? '다른 기기의 원문' : '이 기기의 초안',
                    ),
                    subtitle: Text(
                      DateTime.fromMillisecondsSinceEpoch(
                        int.tryParse(keys[i].split('_').last) ?? 0,
                      ).toString(),
                    ),
                    onTap: () => Navigator.pop(ctx, keys[i]),
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('닫기'),
          ),
        ],
      ),
    );
    if (!mounted || selected == null) return;
    final content = prefs.getString(selected) ?? '';
    Map<String, dynamic> data;
    try {
      data = Map<String, dynamic>.from(jsonDecode(content) as Map);
    } catch (_) {
      data = {'text': content, 'archives': _archives};
    }
    await prefs.setString(
      'tta_conflict_draft_${DateTime.now().millisecondsSinceEpoch}',
      jsonEncode({'text': _controller.text, 'archives': _archives}),
    );
    if (!mounted) return;
    _controller.text = data['text'] as String? ?? '';
    setState(() {
      _archives = FirestoreService.safeParseArchives(data['archives']);
      _isDirty = true;
    });
    await FirestoreService.saveEditorDraft(
      _controller.text,
      _archives,
      _revision,
    );
  }

  Future<void> _resolveRemote() async {
    final remote = _pendingRemote;
    if (remote == null) return;
    final useRemote = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('다른 기기의 변경 내용'),
        content: const Text('내 초안을 보관한 뒤 다른 기기의 내용을 불러올 수 있어요.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('내 초안 유지'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('초안 보관 후 불러오기'),
          ),
        ],
      ),
    );
    if (!mounted || useRemote == null || _pendingRemote != remote) return;
    if (useRemote) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'tta_conflict_draft_${DateTime.now().millisecondsSinceEpoch}',
        jsonEncode({'text': _controller.text, 'archives': _archives}),
      );
      if (!mounted || _pendingRemote != remote) return;
      _revision = (remote['revision'] as num?)?.toInt() ?? 0;
      _lastSyncedText = remote['text'] as String? ?? '';
      _applyingRemote = true;
      _controller.value = TextEditingValue(
        text: _lastSyncedText,
        selection: const TextSelection.collapsed(offset: 0),
      );
      _applyingRemote = false;
      setState(() {
        _archives = FirestoreService.safeParseArchives(remote['archives']);
        _isDirty = false;
        _pendingRemote = null;
      });
      await FirestoreService.cacheRemoteDraft(
        _currentText,
        _archives,
        _revision,
      );
      FirestoreService.updateActiveData(_currentText, _archives);
    } else {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'tta_conflict_remote_${DateTime.now().millisecondsSinceEpoch}',
        jsonEncode(remote),
      );
      if (!mounted || _pendingRemote != remote) return;
      setState(() {
        _revision = (remote['revision'] as num?)?.toInt() ?? 0;
        _pendingRemote = null;
        _isDirty = true;
      });
      await FirestoreService.saveEditorDraft(
        _controller.text,
        _archives,
        _revision,
      );
    }
  }

  // ─── 에디터 스크롤을 맨 아래로 내리고 커서를 맨 끝에 배치하는 헬퍼 함수 ────
  void _scrollToBottomAndPositionCursor() {
    if (!mounted) return;

    // 1. 커서를 입력창 텍스트 맨 마지막 글자 위치로 이동시킵니다.
    final textLength = _controller.text.length;
    _controller.selection = TextSelection.collapsed(offset: textLength);

    // 2. 화면 프레임 렌더링이 완료된 직후(PostFrameCallback) 스크롤을 하단으로 이동시킵니다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  // ─── 저장된 텍스트 불러오기 ─────────────────────────────────
  Future<void> _loadSavedText() async {
    try {
      final savedData = await FirestoreService.loadLastDraft();
      if (savedData != null && mounted) {
        if (((savedData['revision'] as num?)?.toInt() ?? 0) < _revision) return;
        final text = savedData['text'] as String? ?? '';
        final archives = FirestoreService.safeParseArchives(
          savedData['archives'],
        );

        if (_isDirty) return;
        _revision = (savedData['revision'] as num?)?.toInt() ?? 0;
        NotificationService.currentRevision = _revision;
        _isDirty = savedData['isDirty'] == true;
        _lastSyncedText = _isDirty ? '' : text;
        _applyingRemote = true;
        _controller.text = text;
        _applyingRemote = false;
        setState(() {
          _archives = archives;
        });

        FirestoreService.updateActiveData(
          text,
          archives,
        ); // 💡 활성 텍스트 실시간 스트림에 발행
        _scrollToBottomAndPositionCursor(); // 💡 텍스트가 채워진 후 스크롤 하단 고정

        if (_isDirty) {
          await NotificationService.reconcile();
          return;
        }

        await NotificationService.scheduleDocument(text, archives);
      }
    } catch (_) {
      // 불러오기 실패해도 앱은 계속 실행
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
        _openRequestedPlan();
      }
    }
  }

  // ─── 클라우드 변경 감지 시 각 기기에서 알림 자동 재예약 ─────────────
  void _startCloudSyncForAlarms() {
    _todayTextSub = FirestoreService.watchTodayText().listen((
      incomingData,
    ) async {
      if (incomingData == null || !mounted) return;

      final incomingRevision = (incomingData['revision'] as num?)?.toInt() ?? 0;
      if (incomingRevision < _revision ||
          incomingRevision < NotificationService.currentRevision ||
          incomingRevision < _appliedCloudRevision) {
        return;
      }
      final incomingText = incomingData['text'] as String? ?? '';
      // A local unsaved draft based on this revision is not a remote conflict.
      // In particular, keep its archive move intact across a crash/restart.
      if (_isDirty && incomingRevision <= _revision) return;
      final incomingArchives =
          incomingData['archives'] as List<Map<String, String>>? ?? [];

      try {
        bool changed = false;
        // 다른 기기에서 저장된 텍스트를 현재 에디터에도 반영
        if (_controller.text != incomingText) {
          if (_isDirty || !_controller.value.composing.isCollapsed) {
            if (incomingText != _lastSubmittedText) {
              setState(() => _pendingRemote = incomingData);
            }
          } else {
            final selection = _controller.selection;
            _revision = incomingRevision;
            NotificationService.currentRevision = _revision;
            _lastSyncedText = incomingText;
            _applyingRemote = true;
            _controller.value = TextEditingValue(
              text: incomingText,
              selection: TextSelection.collapsed(
                offset: selection.isValid
                    ? selection.extentOffset.clamp(0, incomingText.length)
                    : 0,
              ),
            );
            _applyingRemote = false;
            changed = true;
          }
        }

        // 아카이브 목록도 클라우드와 동기화
        if (_pendingRemote == null &&
            _archives.toString() != incomingArchives.toString()) {
          setState(() {
            _archives = incomingArchives;
          });
          changed = true;
        }

        // 핵심: 클라우드 텍스트 변경 시 이 기기에서도 시스템 알림 재예약
        if (changed || incomingRevision > _appliedCloudRevision) {
          _appliedCloudRevision = incomingRevision;
          NotificationService.currentRevision = incomingRevision;
          await NotificationService.scheduleDocument(
            incomingText,
            incomingArchives,
          );
        }
      } catch (_) {
        // 스트림 콜백 예외로 앱이 종료되지 않도록 보호
      }
    });
  }

  // ─── 저장 버튼 동작 ─────────────────────────────────────────
  Future<void> _onSave() async {
    if (widget.preview) return;
    if (_isSaving) {
      _saveAgain = _controller.text != _lastSubmittedText;
      return;
    }
    if (_pendingRemote != null) {
      await _resolveRemote();
      return;
    }
    final submittedText = _controller.text;
    _lastSubmittedText = submittedText;
    setState(() => _isSaving = true);
    try {
      final today = DateTime.now();
      final docId =
          '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
      final savedRevision = await FirestoreService.saveScheduleText(
        docId: docId,
        text: submittedText,
        expectedRevision: _revision,
        archives: _archives, // 💡 아카이브도 함께 저장
      );

      _revision = savedRevision;
      _appliedCloudRevision = savedRevision;
      final superseded = savedRevision < NotificationService.currentRevision;
      if (!superseded) NotificationService.currentRevision = savedRevision;
      if (_controller.text != submittedText) {
        await FirestoreService.saveEditorDraft(
          _controller.text,
          _archives,
          _revision,
        );
      }
      _lastSyncedText = submittedText;
      _isDirty = _controller.text != submittedText;
      // 💡 저장 성공 시, 백그라운드 & 인앱 실제 알람 스케줄 예약
      if (!superseded) {
        await NotificationService.scheduleDocument(submittedText, _archives);
      }

      if (mounted && !_saveAgain) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('계획을 서랍에 담았어요'),
            backgroundColor: AppColors.accent,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        );
      }
    } catch (e) {
      if (e is ScheduleConflict) {
        final latest = await FirestoreService.loadLatestSaved();
        if (mounted && latest != null) setState(() => _pendingRemote = latest);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is ScheduleConflict
                  ? '내 초안을 보관했어요. 다른 기기의 변경을 확인해주세요.'
                  : '이 기기에 임시저장했어요. 연결 후 다시 저장해주세요.',
            ),
            backgroundColor: Colors.orange.shade400,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        );
      }
    } finally {
      final retry = _saveAgain;
      _saveAgain = false;
      if (mounted) {
        setState(() => _isSaving = false);
        if (retry) unawaited(_onSave());
      }
    }
  }

  // ─── 드래그된 영역 아카이브(보관) 처리 ─────────────────────────────
  void _archiveSelection() {
    final selection = _controller.selection;
    if (!selection.isValid || selection.isCollapsed) return;

    final start = selection.start;
    final end = selection.end;
    final selectedText = _controller.text.substring(start, end).trim();

    if (selectedText.isEmpty) return;

    // 첫 날짜와 마지막 날짜를 추출하여 제목 자동 생성
    final dateRegExp = RegExp(
      r'\d{1,4}[.\-/년]?\s*\d{1,2}[.\-/월]?\s*\d{1,2}[일]?',
    );
    final matches = dateRegExp.allMatches(selectedText);

    String title = '보관된 기록';
    if (matches.isNotEmpty) {
      final firstDate = matches.first.group(0)!;
      final lastDate = matches.last.group(0)!;
      if (firstDate == lastDate) {
        title = '$firstDate 기록';
      } else {
        title = '$firstDate ~ $lastDate 기록';
      }
    } else {
      // 날짜가 없으면 오늘 날짜로 기록
      final now = DateTime.now();
      title = '${now.month}월 ${now.day}일 보관된 기록';
    }

    // 에디터에서 선택된 텍스트 물리적 삭제
    final newText = _controller.text.replaceRange(start, end, '');
    _controller.text = newText;

    // 아카이브 목록 맨 위에 새 아코디언 데이터 추가
    setState(() {
      _archives.insert(0, {'title': title, 'content': selectedText});
      _hasSelection = false;
    });

    // 보관 직후 자동 저장하여 클라우드에 즉시 동기화
    _onSave();
  }

  // ─── 아카이브 해제 (다시 꺼내기) ─────────────────────────────
  Future<void> _unarchive(int index) async {
    if (_isRestoringArchive ||
        _isSaving ||
        index < 0 ||
        index >= _archives.length) {
      return;
    }
    _isRestoringArchive = true;
    final archive = _archives[index];
    final content = archive['content'] ?? '';
    final selection = _controller.selection;
    final insertion = insertArchiveAtCaret(
      _controller.text,
      content,
      selection.isValid ? selection.extentOffset : -1,
    );

    setState(() {
      _archives.removeAt(index);
      _wholeDocumentMode = false;
    });

    // Restore at the current caret without replacing selected/original text.
    final newText = insertion.text;
    _controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: insertion.start),
    );

    // 복구 직후 자동 저장
    try {
      if (!widget.preview) {
        await FirestoreService.saveEditorDraft(newText, _archives, _revision);
      }
      await _onSave();
    } finally {
      if (mounted) setState(() => _isRestoringArchive = false);
    }
  }

  // ─── 커서 위치에 상용구 텍스트를 직접 주입하는 컨트롤러 로직 ─────────────
  void _insertTextAtCursor(String content) {
    final selection = _controller.selection;
    final int start = selection.isValid
        ? selection.start
        : _controller.text.length;
    final int end = selection.isValid ? selection.end : _controller.text.length;
    final String newText = _controller.text.replaceRange(start, end, content);
    _controller.text = newText;
    _controller.selection = TextSelection.collapsed(
      offset: start + content.length,
    );
    _focusNode.requestFocus();

    // 칩 선택 즉시 패널을 닫힘 상태로 복귀
    setState(() => _isSnippetExpanded = false);
  }

  // ─── Firestore 기반 상용구 불러오기 ─────────────────────────────────────
  // fetchAutoPlans(): schedules/user_default 부모 문서에서 직접 접근
  // isDirty 플래그 검사 및 역방향 Push도 내부적으로 자동 수행됨
  Future<void> _loadAutoPlans() async {
    final plans = await FirestoreService.fetchAutoPlans();
    if (mounted && plans.isNotEmpty) {
      setState(() => _autoPlans = plans);
    }
  }

  // ─── + 버튼 클릭 시 새 상용구 텍스트를 입력받는 모달 팝업 ─────────────────
  Future<void> _showAddPlanDialog() async {
    final TextEditingController dialogController = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.editorSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          '새 자동 계획 추가',
          style: TextStyle(
            color: AppColors.ink,
            fontWeight: FontWeight.w700,
            fontSize: 16,
          ),
        ),
        content: TextField(
          controller: dialogController,
          maxLines: 3,
          autofocus: true,
          style: const TextStyle(color: AppColors.textDark, fontSize: 14),
          decoration: InputDecoration(
            hintText: '예: 월요일 운동: [맨몸 근력 15분]',
            hintStyle: TextStyle(
              color: AppColors.textGray.withValues(alpha: 0.5),
              fontSize: 13,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: AppColors.divider),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: AppColors.accent),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text(
              '취소',
              style: TextStyle(color: AppColors.textGray),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, dialogController.text.trim()),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              '추가',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (result != null && result.isNotEmpty && mounted) {
      // UI 업데이트 먼저 (사용자 반응성 확보)
      setState(() => _autoPlans.add(result));
      // arrayUnion 델타 연산 → 서버에 원소 하나만 삽입 (다중 기기 충돌 방지)
      await FirestoreService.addAutoPlan(result);
    }
  }

  @override
  void dispose() {
    _previewDebounce?.cancel();
    editRequestNotifier.removeListener(_openRequestedPlan);
    _searchController.dispose();
    if (!widget.preview) {
      NotificationService.onReconcile = null;
      NotificationService.onWeeklyFallback = null;
    }
    _todayTextSub?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    _scrollController.dispose(); // 💡 사용이 끝난 메모리 자원 반납
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width > 768;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (_keyboardWasVisible && !keyboardVisible && _mobileEditing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && MediaQuery.viewInsetsOf(context).bottom == 0) {
          setState(() {
            _mobileEditing = false;
            _lastEditorTap = null;
          });
        }
      });
    }
    _keyboardWasVisible = keyboardVisible;
    final typingOnly =
        !isWide &&
        _editorFocused &&
        MediaQuery.viewInsetsOf(context).bottom > 0;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: typingOnly ? null : _buildAppBar(),
      body: SafeArea(
        top: typingOnly,
        bottom: false,
        child: Column(
          children: [
            if (_isLoading) const LinearProgressIndicator(minHeight: 2),
            if (!typingOnly)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        onSubmitted: (_) => _showSearchResults(),
                        decoration: InputDecoration(
                          hintText: '계획·보관 기록 검색',
                          prefixIcon: const Icon(Icons.search_rounded),
                          filled: true,
                          fillColor: AppColors.editorSurface,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '다음 검색 결과',
                      onPressed: _findNext,
                      icon: const Icon(Icons.arrow_downward_rounded),
                    ),
                    PopupMenuButton<String>(
                      tooltip: '문서 도구',
                      icon: const Icon(Icons.more_horiz_rounded),
                      onSelected: (action) {
                        if (action == 'history') _restoreDraftHistory();
                        if (action == 'copy') {
                          Clipboard.setData(
                            ClipboardData(text: _controller.text),
                          );
                        }
                        if (action == 'mode') {
                          setState(
                            () => _wholeDocumentMode = !_wholeDocumentMode,
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                _wholeDocumentMode
                                    ? '여러 날짜를 이어서 선택할 수 있어요. 긴 문서는 입력이 느려질 수 있어요.'
                                    : '기록 전체를 유지하면서 보이는 구간만 편집해요.',
                              ),
                              duration: const Duration(seconds: 5),
                            ),
                          );
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: 'copy',
                          child: Text('원문 전체 복사'),
                        ),
                        const PopupMenuItem(
                          value: 'history',
                          child: Text('동시 수정 때 보호한 초안'),
                        ),
                        PopupMenuItem(
                          value: 'mode',
                          child: Text(
                            _wholeDocumentMode
                                ? '빠른 편집으로 돌아가기'
                                : '여러 날짜를 한 번에 선택하기',
                          ),
                        ),
                      ],
                    ),
                    if (Theme.of(context).platform == TargetPlatform.android)
                      IconButton(
                        tooltip: '알림과 일정 지킴이 설정',
                        onPressed: () {
                          showDialog<void>(
                            context: context,
                            builder: (_) => const ScheduleSettingsDialog(),
                          );
                        },
                        icon: const Icon(Icons.layers_outlined),
                      ),
                  ],
                ),
              ),
            if (_pendingRemote != null && !typingOnly)
              MaterialBanner(
                content: const Text('다른 기기에서 변경한 계획이 있어요. 현재 초안을 보호하고 있어요.'),
                actions: [
                  TextButton(
                    onPressed: _resolveRemote,
                    child: const Text('변경 확인'),
                  ),
                ],
              ),
            Expanded(
              key: const ValueKey('editor-workspace'),
              child: isWide
                  ? _buildWideLayout()
                  : _buildEditor(typingOnly: typingOnly),
            ),
          ],
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      backgroundColor: AppColors.panel,
      elevation: 0,
      title: Row(
        children: const [
          PlannerBrand(size: 26),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              '윤준식 스케줄러',
              style: TextStyle(
                color: AppColors.ink,
                fontWeight: FontWeight.w800,
                fontSize: 18,
                letterSpacing: 0.5,
              ),
            ),
          ),
        ],
      ),
      actions: [
        if (_hasSelection)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 8.0),
            child: ElevatedButton.icon(
              onPressed: _archiveSelection,
              icon: const Icon(Icons.archive_rounded, size: 16),
              label: const Text(
                '보관하기',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accent.withValues(alpha: 0.15),
                foregroundColor: AppColors.ink,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(right: 16, top: 8, bottom: 8),
          child: _isSaving && !_isDirty
              ? const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.accent,
                    ),
                  ),
                )
              : PlannerButton(
                  label: _isSaving ? '수정본 저장' : '저장',
                  icon: Icons.check_rounded,
                  isSmall: true,
                  onPressed: _onSave, // 이제 진짜 파이어베이스에 저장!
                ),
        ),
      ],
    );
  }

  /// 데스크톱: 좌우 2분할
  Widget _buildWideLayout() {
    return Row(
      children: [
        // 왼쪽: 에디터 입력창
        Expanded(flex: 5, child: _buildEditor()),
        // 구분선
        const SizedBox(width: 4),
        // 오른쪽: 실시간 미리보기
        Expanded(flex: 4, child: _buildPreviewPanel()),
      ],
    );
  }

  /// 실제 글쓰기 에디터 영역 (Stack으로 감싸 스니펫 패널을 에디터 위에 오버레이)
  Widget _buildEditor({bool typingOnly = false}) {
    final platform = Theme.of(context).platform;
    final mobileTapGate =
        MediaQuery.sizeOf(context).width <= 768 &&
        (platform == TargetPlatform.android || platform == TargetPlatform.iOS);
    return Stack(
      children: [
        // ── 기존 에디터 컨테이너 (레이아웃 변경 없이 그대로 유지) ──────────
        Container(
          margin: EdgeInsets.all(typingOnly ? 0 : 16),
          decoration: typingOnly
              ? const BoxDecoration(color: AppColors.editorSurface)
              : AppColors.paper(),
          child: Column(
            children: [
              // 에디터 상단 라벨
              if (!typingOnly)
                NotebookHeading(
                  title: '나의 계획 노트',
                  subtitle: _wholeDocumentMode
                      ? '전체 선택 모드 · 여러 날짜를 한 번에 선택'
                      : '빠른 편집 · 긴 기록도 가볍게',
                ),

              // 💡 아카이브(보관된 과거 기록) 목록 영역
              if (_archives.isNotEmpty && !typingOnly)
                Container(
                  constraints: const BoxConstraints(maxHeight: 250),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: AppColors.divider),
                    ),
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _archives.length,
                    itemBuilder: (context, index) {
                      final archive = _archives[index];
                      return Theme(
                        data: Theme.of(
                          context,
                        ).copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          key: PageStorageKey(
                            'home_${archive['title'] ?? '보관된 기록'}',
                          ),
                          collapsedBackgroundColor: AppColors.panel.withValues(
                            alpha: 0.3,
                          ),
                          backgroundColor: AppColors.panel.withValues(
                            alpha: 0.1,
                          ),
                          leading: const Icon(
                            Icons.inventory_2_rounded,
                            color: AppColors.ink,
                            size: 20,
                          ),
                          title: Text(
                            archive['title'] ?? '보관된 기록',
                            style: const TextStyle(
                              color: AppColors.textDark,
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                          children: [
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.6),
                                border: Border(
                                  top: BorderSide(color: AppColors.divider),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    archive['content'] ?? '',
                                    style: const TextStyle(
                                      color: AppColors.textGray,
                                      fontSize: 13,
                                      height: 1.6,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: OutlinedButton.icon(
                                      onPressed: () => _unarchive(index),
                                      icon: const Icon(
                                        Icons.unarchive_rounded,
                                        size: 14,
                                      ),
                                      label: const Text(
                                        '다시 에디터로 꺼내기',
                                        style: TextStyle(fontSize: 12),
                                      ),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: AppColors.accent,
                                        side: BorderSide(
                                          color: AppColors.accent.withValues(
                                            alpha: 0.5,
                                          ),
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 8,
                                        ),
                                        minimumSize: Size.zero,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),

              // 텍스트 입력창
              Expanded(
                key: const ValueKey('document-input'),
                child: Padding(
                  padding: EdgeInsets.all(typingOnly ? 12 : 16),
                  child: Listener(
                    onPointerDown: (event) {
                      _tapPosition = event.position;
                      _tapTime = event.timeStamp;
                    },
                    child: Focus(
                      onFocusChange: (focused) {
                        if (_editorFocused != focused) {
                          setState(() {
                            _editorFocused = focused;
                            if (!focused) {
                              _mobileEditing = false;
                              _lastEditorTap = null;
                            }
                          });
                        }
                      },
                      child: _wholeDocumentMode
                          ? TextField(
                              readOnly: mobileTapGate && !_mobileEditing,
                              showCursor: true,
                              onTapAlwaysCalled: true,
                              onTap: mobileTapGate
                                  ? () => _onMobileEditorTap(_controller)
                                  : null,
                              controller: _controller,
                              focusNode: _focusNode,
                              scrollController: _scrollController,
                              maxLines: null,
                              expands: true,
                              textAlignVertical: TextAlignVertical.top,
                              style: const TextStyle(
                                color: AppColors.textDark,
                                fontSize: 15,
                                height: 1.8,
                              ),
                              decoration: const InputDecoration(
                                border: InputBorder.none,
                              ),
                            )
                          : VirtualDocumentEditor(
                              readOnly: mobileTapGate && !_mobileEditing,
                              onTap: mobileTapGate ? _onMobileEditorTap : null,
                              controller: _controller,
                              hintText: _placeholderText,
                              style: const TextStyle(
                                color: AppColors.textDark,
                                fontSize: 15,
                                height: 1.8,
                              ),
                            ),
                    ),
                  ),
                ),
              ),

              // 하단 여백: 스니펫 Collapsed Bar 높이만큼 확보하여 텍스트 영역 침범 방지
              SizedBox(height: typingOnly ? 0 : 52),
            ],
          ),
        ),

        // ── 스니펫 패널 오버레이 (에디터를 축소하지 않고 위를 덮어 가림) ───
        if (!typingOnly) _buildSnippetOverlay(),
      ],
    );
  }

  /// 자동 계획 입력 섹션 - 오버레이 확장형 패널
  /// - Positioned.fill + Align.bottomCenter로 에디터 하단에 고정
  /// - 닫힌 상태: 앞 2개 칩 미리보기 + ^ 버튼
  /// - 열린 상태: 화면 50% 높이까지 펼쳐지며 세로 스크롤 ListView + + 버튼 노출
  Widget _buildSnippetOverlay() {
    return Positioned.fill(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: _isSnippetExpanded
            ? _buildExpandedPanel()
            : _buildCollapsedBar(),
      ),
    );
  }

  /// 접힌 상태 바 (Collapsed Bar)
  Widget _buildCollapsedBar() => Container(
    margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    decoration: BoxDecoration(
      color: AppColors.panel,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: AppColors.divider),
      boxShadow: const [
        BoxShadow(
          color: Color(0x16000000),
          offset: Offset(0, 3),
          blurRadius: 8,
        ),
      ],
    ),
    child: Row(
      children: [
        const Icon(Icons.bolt_rounded, color: AppColors.ink, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ..._autoPlans
                    .take(2)
                    .map(
                      (content) => Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(
                          label: Text(
                            content.characters.take(10).join(),
                            style: const TextStyle(fontSize: 11),
                          ),
                          onPressed: () => _insertTextAtCursor(content),
                        ),
                      ),
                    ),
                if (_autoPlans.length > 2)
                  Text(
                    '+${_autoPlans.length - 2}개',
                    style: const TextStyle(fontSize: 11),
                  ),
              ],
            ),
          ),
        ),
        IconButton(
          tooltip: '자동 계획 펼치기',
          onPressed: () => setState(() => _isSnippetExpanded = true),
          icon: const Icon(Icons.expand_less_rounded),
        ),
      ],
    ),
  );

  /// 펼친 상태 패널 (Expanded Panel)
  /// 에디터를 줄이지 않고 Z축 오버레이로 최대 화면 50% 높이까지 덮음
  Widget _buildExpandedPanel() {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 화면 전체 높이의 50%를 최대 높이로 제한 (에디터를 완전히 가리지 않도록)
        final double maxPanelHeight = MediaQuery.of(context).size.height * 0.5;

        return Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          constraints: BoxConstraints(maxHeight: maxPanelHeight),
          decoration: BoxDecoration(
            color: AppColors.editorSurface.withValues(alpha: 0.98),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
            boxShadow: [
              BoxShadow(
                color: AppColors.accent.withValues(alpha: 0.15),
                blurRadius: 20,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 패널 헤더: 제목 + + 버튼 + 닫기(V) 버튼
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AppColors.panel.withValues(alpha: 0.6),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(20),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.bolt_rounded,
                      color: AppColors.ink,
                      size: 16,
                    ),
                    const SizedBox(width: 6),
                    const Text(
                      '자동 계획 입력',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    // - 버튼: 삭제 모드 토글 (활성화 시 빨간색으로 강조)
                    GestureDetector(
                      onTap: () =>
                          setState(() => _isDeleteMode = !_isDeleteMode),
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: _isDeleteMode
                              ? Colors.red.withValues(alpha: 0.15)
                              : AppColors.accent.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.remove_rounded,
                          color: _isDeleteMode
                              ? Colors.red.shade400
                              : AppColors.ink,
                          size: 18,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    // + 버튼: 새 상용구 추가 다이얼로그 호출
                    GestureDetector(
                      onTap: _showAddPlanDialog,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: AppColors.accent.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.add_rounded,
                          color: AppColors.ink,
                          size: 18,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    // V 버튼: 패널 닫기
                    GestureDetector(
                      onTap: () => setState(() {
                        _isSnippetExpanded = false;
                        _isDeleteMode = false; // 패널 닫힐 때 삭제 모드도 초기화
                      }),
                      child: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: AppColors.ink,
                        size: 22,
                      ),
                    ),
                  ],
                ),
              ),

              // 세로 스크롤 상용구 목록 (ListView: 위아래로 스크롤 가능)
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  itemCount: _autoPlans.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: AppColors.divider),
                  itemBuilder: (context, index) {
                    final content = _autoPlans[index];
                    return ListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      title: Text(
                        content,
                        style: const TextStyle(
                          color: AppColors.textDark,
                          fontSize: 13,
                          height: 1.5,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      // 삭제 모드 활성화 시 아이콘을 빨간 휴지통으로 교체하여 시각적 피드백 제공
                      trailing: _isDeleteMode
                          ? Icon(
                              Icons.delete_outline_rounded,
                              size: 16,
                              color: Colors.red.shade400,
                            )
                          : const Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 12,
                              color: AppColors.textGray,
                            ),
                      // 탭 이벤트: 삭제 모드 여부에 따라 분기
                      // - 일반 모드: 텍스트 주입 + 패널 닫힘
                      // - 삭제 모드: 확인 모달 표시 후 예/아니오 결과에 따라 처리 (둘 다 모드 종료)
                      onTap: () async {
                        if (_isDeleteMode) {
                          // 칩 이름을 최대 15자로 잘라 모달 제목에 표시
                          final String chipName = content.characters
                              .take(15)
                              .join();
                          final String displayName =
                              content.characters.length > 15
                              ? '$chipName...'
                              : chipName;

                          final bool? confirmed = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              backgroundColor: AppColors.editorSurface,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                              title: const Text(
                                '상용구 삭제',
                                style: TextStyle(
                                  color: Colors.red,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 16,
                                ),
                              ),
                              content: Text(
                                '[$displayName]을 삭제하시겠습니까?',
                                style: const TextStyle(
                                  color: AppColors.textDark,
                                  fontSize: 14,
                                ),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text(
                                    '아니오',
                                    style: TextStyle(color: AppColors.textGray),
                                  ),
                                ),
                                ElevatedButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.red.shade400,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  child: const Text(
                                    '예',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );

                          // 예: UI에서 먼저 제거 후 arrayRemove 델타 연산으로 서버에서도 삭제
                          if (confirmed == true && mounted) {
                            setState(() => _autoPlans.removeAt(index));
                            await FirestoreService.removeAutoPlan(content);
                          }

                          // 예/아니오 둘 다 삭제 모드 종료
                          if (mounted) setState(() => _isDeleteMode = false);
                        } else {
                          // 일반 모드: 텍스트 주입 + 패널 자동 닫힘
                          _insertTextAtCursor(content);
                        }
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 데스크톱 오른쪽 실시간 미리보기 Panel
  Widget _buildPreviewPanel() => Container(
    margin: const EdgeInsets.all(16),
    decoration: AppColors.paper(mint: true),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const NotebookHeading(
          title: '일정 미리보기',
          subtitle: '날짜와 메모를 한눈에',
          icon: Icons.view_agenda_outlined,
          mint: true,
        ),
        Expanded(
          child: _previewText.isEmpty
              ? const Center(child: Text('계획을 쓰면 날짜와 메모가 여기에 보여요'))
              : TtaTextPainter(text: _previewText),
        ),
      ],
    ),
  );
}

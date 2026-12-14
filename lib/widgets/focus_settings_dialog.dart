import 'package:flutter/material.dart';

import '../engine/plan_completion.dart';

class FocusSettingsDialog extends StatefulWidget {
  const FocusSettingsDialog({super.key});

  @override
  State<FocusSettingsDialog> createState() => _FocusSettingsDialogState();
}

class _FocusSettingsDialogState extends State<FocusSettingsDialog>
    with WidgetsBindingObserver {
  List<BlockedApp>? _apps;
  Set<String> _selected = {};
  bool _enabled = false;
  bool _connected = false;
  int _pendingChecks = 0;
  bool _overnight = false;
  bool _activeSelection = false;
  bool _busy = false;
  String? _error;
  String _search = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) _load();
  }

  Future<void> _load() async {
    try {
      final settings = await PlanCompletion.appSettings();
      if (!mounted) return;
      setState(() {
        _apps = settings.apps;
        _selected = settings.selected;
        _enabled = settings.enabled;
        _connected = settings.connected;
        _pendingChecks = settings.pendingChecks;
        _overnight = settings.overnight;
        _activeSelection = settings.activeSelection;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '앱 목록을 불러올 수 없어요.');
    }
  }

  Future<void> _change(Future<Set<String>?> Function() choose) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final selected = await choose();
      if (selected == null) return;
      await PlanCompletion.setApps(selected);
      await _load();
    } catch (_) {
      if (mounted) setState(() => _error = '차단 앱 설정을 저장할 수 없어요.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openAccessibility() async {
    try {
      await PlanCompletion.openAndroidSettings();
    } catch (_) {
      if (mounted) setState(() => _error = '접근성 설정을 열 수 없어요.');
    }
  }

  String get _status {
    if (!_enabled) return '앱 선택 후 접근성 설정에서 스케줄러 앱 차단을 켜주세요.';
    if (!_connected) return '접근성 서비스에 연결되지 않았어요. 설정에서 차단을 다시 켜주세요.';
    if (_activeSelection && _overnight) return '마지막 계획 종료 · 다음 하루 브리핑까지 차단 중';
    if (!_activeSelection && _selected.isNotEmpty) {
      return '선택한 앱은 다음 계획이 시작되면 적용돼요.';
    }
    if (!_activeSelection) return '접근성이 연결됐어요. 차단할 앱을 선택하세요.';
    if (_pendingChecks == 0) return '차단 준비 완료. 오늘의 미완료 계획이 생기면 선택한 앱을 차단해요.';
    return '차단 중 · 오늘의 미완료 계획 $_pendingChecks개';
  }

  @override
  Widget build(BuildContext context) {
    final apps = (_apps ?? [])
        .where(
          (app) =>
              app.label.toLowerCase().contains(_search) ||
              app.id.toLowerCase().contains(_search),
        )
        .toList();
    final error = _error;
    return AlertDialog(
      title: const Text('차단할 앱 선택'),
      content: SizedBox(
        width: 440,
        height: 365,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_apps != null) Text(_status),
            const Text('변경은 다음 계획 시작부터 적용돼요. 다음 날 계획이 없으면 차단이 유지돼요.'),
            if (_apps != null && !_connected)
              TextButton(
                onPressed: _openAccessibility,
                child: const Text('접근성 설정에서 스케줄러 허용'),
              ),
            TextField(
              decoration: const InputDecoration(
                labelText: '설치된 앱 검색',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (value) =>
                  setState(() => _search = value.trim().toLowerCase()),
            ),
            if (error != null) Text(error),
            const SizedBox(height: 8),
            Expanded(
              child: _apps == null && error == null
                  ? const Center(child: CircularProgressIndicator())
                  : apps.isEmpty
                  ? const Center(child: Text('표시할 앱이 없어요.'))
                  : ListView.builder(
                      itemCount: apps.length,
                      itemBuilder: (_, i) {
                        final app = apps[i];
                        return CheckboxListTile(
                          value: _selected.contains(app.id),
                          title: Text(app.label),
                          subtitle: Text(
                            app.id,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          contentPadding: EdgeInsets.zero,
                          onChanged: _busy
                              ? null
                              : (value) => _change(() async {
                                  final selected = {..._selected};
                                  if (value == true) {
                                    selected.add(app.id);
                                  } else {
                                    selected.remove(app.id);
                                  }
                                  return selected;
                                }),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('닫기'),
        ),
      ],
    );
  }
}

import 'dart:io';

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
            const Text('오늘의 지난 계획을 모두 완료하면 선택한 앱을 다시 사용할 수 있어요.'),
            if (Platform.isAndroid) ...[
              if (!_enabled)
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
            ] else
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () => _change(() async {
                        final file = await PlanCompletion.chooseWindowsApp();
                        if (file == null) return null;
                        return {
                          ..._selected.where(
                            (id) => id.toLowerCase() != file.toLowerCase(),
                          ),
                          file,
                        };
                      }),
                icon: const Icon(Icons.add),
                label: const Text('실행 파일 선택'),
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

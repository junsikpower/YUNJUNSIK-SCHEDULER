import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;

import '../engine/browser_focus_bridge.dart';
import '../engine/plan_completion.dart';

class SiteFocusDialog extends StatefulWidget {
  const SiteFocusDialog({super.key});

  @override
  State<SiteFocusDialog> createState() => _SiteFocusDialogState();
}

class _SiteFocusDialogState extends State<SiteFocusDialog> {
  final _address = TextEditingController();
  List<BlockedSite>? _sites;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final sites = await PlanCompletion.loadSites();
      if (mounted) setState(() => _sites = sites);
    } catch (_) {
      if (mounted) setState(() => _error = '저장된 사이트를 불러올 수 없어요.');
    }
  }

  Future<void> _add() async {
    final sites = _sites;
    if (sites == null || _saving) return;
    try {
      final site = BlockedSite.parse(_address.text);
      if (sites.any((existing) => existing.address == site.address)) {
        setState(() => _error = '이미 추가한 주소예요.');
        return;
      }
      if (await _save([...sites, site]) && mounted) _address.clear();
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  Future<bool> _save(List<BlockedSite> sites) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await PlanCompletion.setSites(sites);
      if (mounted) setState(() => _sites = sites);
      return true;
    } catch (_) {
      if (mounted) setState(() => _error = '차단 사이트를 저장할 수 없어요.');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openExtensionFolder() async {
    final folder = Directory(
      path.join(path.dirname(Platform.resolvedExecutable), 'browser_extension'),
    );
    try {
      if (!await folder.exists()) throw StateError('Missing extension folder');
      await Process.start('explorer.exe', [folder.path]);
    } catch (_) {
      if (mounted) setState(() => _error = '확장 프로그램 폴더를 열 수 없어요.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final sites = _sites;
    final error = _error;
    return AlertDialog(
      title: const Text('차단할 사이트 설정'),
      content: SizedBox(
        width: 460,
        height: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '변경은 다음 계획 시작부터 적용돼요. 마지막 계획이 끝나면 다음 하루 브리핑까지 차단돼요. 다음 날 계획이 없으면 차단이 유지돼요.',
            ),
            StreamBuilder<bool>(
              stream: PlanCompletion.browser.connections,
              initialData: PlanCompletion.browser.connected,
              builder: (context, snapshot) => Text(
                snapshot.data == true
                    ? '브라우저 확장 프로그램이 연결됐어요.'
                    : 'Chrome 또는 Edge에서 스케줄러 확장 프로그램을 불러오세요.',
              ),
            ),
            TextButton.icon(
              onPressed: _openExtensionFolder,
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('확장 프로그램 폴더 열기'),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: TextField(
                    controller: _address,
                    keyboardType: TextInputType.url,
                    onSubmitted: (_) => _add(),
                    decoration: const InputDecoration(
                      labelText: '사이트 주소',
                      hintText: 'youtube.com 또는 comic.naver.com',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: sites == null || _saving ? null : _add,
                  child: const Text('추가'),
                ),
              ],
            ),
            if (error != null)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: sites == null && error == null
                  ? const Center(child: CircularProgressIndicator())
                  : sites == null || sites.isEmpty
                  ? const Center(child: Text('추가한 사이트가 없어요.'))
                  : ListView.builder(
                      itemCount: sites.length,
                      itemBuilder: (_, i) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(sites[i].address),
                        trailing: IconButton(
                          tooltip: '삭제',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: _saving
                              ? null
                              : () => _save([
                                  for (
                                    var index = 0;
                                    index < sites.length;
                                    index++
                                  )
                                    if (index != i) sites[index],
                                ]),
                        ),
                      ),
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

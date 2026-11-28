import 'dart:async';
import 'package:flutter/material.dart';
import '../engine/notification_service.dart';

class ScheduleSettingsDialog extends StatefulWidget {
  const ScheduleSettingsDialog({super.key});

  @override
  State<ScheduleSettingsDialog> createState() => _ScheduleSettingsDialogState();
}

class _ScheduleSettingsDialogState extends State<ScheduleSettingsDialog> {
  Map<String, dynamic> _status = {};
  Timer? _refresh;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _readStatus();
    _refresh = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!_busy) _readStatus();
    });
  }

  Future<void> _readStatus() async {
    try {
      final status = await NotificationService.channel
          .invokeMapMethod<String, dynamic>('status');
      if (mounted) setState(() => _status = status ?? {});
    } catch (_) {
      if (mounted) setState(() => _error = '설정을 확인하지 못했어요. 다시 열어 주세요.');
    }
  }

  Future<void> _run(String method, [Map<String, dynamic>? arguments]) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await NotificationService.channel
          .invokeMethod<dynamic>(method, arguments)
          .timeout(const Duration(seconds: 15));
      await _readStatus();
    } catch (_) {
      if (mounted) setState(() => _error = '설정 적용을 기다리고 있어요. 휴대폰 설정을 확인해 주세요.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _allowed(String key) => _status[key] == true ? '허용' : '설정 필요';

  @override
  Widget build(BuildContext context) {
    final enabled = _status['monitorEnabled'] == true;
    final running = _status['monitorRunning'] == true;
    final connected = _status['monitorConnected'] == true;
    final checkedAt = (_status['lastCheckedAt'] as num?)?.toInt() ?? 0;
    final checked = checkedAt > 0
        ? MaterialLocalizations.of(context).formatTimeOfDay(
            TimeOfDay.fromDateTime(
              DateTime.fromMillisecondsSinceEpoch(checkedAt),
            ),
            alwaysUse24HourFormat: true,
          )
        : '연결 확인 대기';
    return AlertDialog(
      title: const Text('알림과 일정 지킴이'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '앱 화면을 닫아도 다른 기기에서 저장한 계획을 받아 알람을 바꿔요. 별도 서버 요금 없이 이용해요.',
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('상시 일정 지킴이'),
                subtitle: Text(
                  !enabled
                      ? '꺼짐 · 주기적으로 일정 확인'
                      : running
                      ? (connected ? '켜짐 · 서버 변경 수신 중' : '켜짐 · 연결 확인 중')
                      : '시작 대기 · 잠시 후 상태를 확인해 주세요',
                ),
                value: enabled,
                onChanged: _busy
                    ? null
                    : (value) => _run('setMonitorEnabled', {'enabled': value}),
              ),
              const Text(
                '켜 두면 조용한 실행 알림이 남고 배터리를 더 사용할 수 있어요. 알림의 ‘지킴이 끄기’로도 멈출 수 있어요.',
              ),
              const SizedBox(height: 12),
              Text(
                '마지막 서버 확인: $checked\n적용한 저장 버전: ${_status['appliedRevision'] ?? 0}',
              ),
              const Divider(height: 28),
              Text(
                '알림: ${_allowed('notifications')}\n정확한 알람: ${_allowed('exact')}\n화면 위 카드: ${_allowed('overlay')}\n잠금화면 알람: ${_allowed('fullScreen')}\n배터리 절전 제외: ${_allowed('batteryUnrestricted')}',
              ),
              const SizedBox(height: 8),
              const Text(
                '갤럭시 설정에서 배터리를 ‘제한 없음’으로 두고 절전·초절전 앱 목록에서도 제외해 주세요. 설정에서 강제 종료하거나 인터넷이 끊기면 다시 연결할 때 갱신해요. 이미 저장한 알람은 기기에서 울려요.',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 4,
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => _run('syncNow'),
                    child: const Text('지금 동기화'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run('requestBatteryPermission'),
                    child: const Text('절전 제외 설정'),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _run('openAppSettings'),
                    child: const Text('앱·배터리 설정'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run('requestOverlayPermission'),
                    child: const Text('화면 위 표시'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run('requestFullScreenPermission'),
                    child: const Text('잠금화면 설정'),
                  ),
                ],
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if ((_status['syncError'] as String? ?? '').isNotEmpty)
                Text('연결 상태: ${_status['syncError']}'),
            ],
          ),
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

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }
}

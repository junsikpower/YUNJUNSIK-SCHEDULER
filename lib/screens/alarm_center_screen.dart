import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../engine/firestore_service.dart';
import '../engine/schedule_parser.dart';
import '../engine/schedule_events.dart';
import '../engine/notification_service.dart';
import '../widgets/focus_settings_dialog.dart';
import '../widgets/plan_checklist.dart';
import '../widgets/site_focus_dialog.dart';

/// 알람 센터 화면
/// - 시스템이 자동으로 예약한 오늘의 알람 목록을 확인하는 화면
/// - 에디터 텍스트를 파싱하여 시작 시간/종료 시간 기준으로 알람 생성
class AlarmCenterScreen extends StatefulWidget {
  final DateTime Function()? clock;
  const AlarmCenterScreen({super.key, this.clock});

  @override
  State<AlarmCenterScreen> createState() => _AlarmCenterScreenState();
}

class _AlarmItem {
  final int id;
  final String time;
  final String label;
  final bool isDigest;

  const _AlarmItem({
    required this.id,
    required this.time,
    required this.label,
    required this.isDigest,
  });
}

class _AlarmCenterScreenState extends State<AlarmCenterScreen>
    with WidgetsBindingObserver {
  final Map<int, bool> _alarmEnabled = {};
  late final Timer _clockTimer;
  String? _scheduleText;
  List<ScheduleEvent> _events = [];
  DateTime? _nextAlarm, _lastRender;

  DateTime get _now => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final now = _now;
      final next = _nextAlarm;
      if ((next != null && !now.isBefore(next)) ||
          (_lastRender?.isAfter(now) ?? false)) {
        setState(() {});
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(() {});
  }

  @override
  void dispose() {
    _clockTimer.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.panel,
        elevation: 0,
        title: Row(
          children: const [
            Text('🔔', style: TextStyle(fontSize: 18)),
            SizedBox(width: 8),
            Text(
              '알림 센터',
              style: TextStyle(
                color: AppColors.ink,
                fontWeight: FontWeight.w800,
                fontSize: 18,
                letterSpacing: 0.5,
              ),
            ),
          ],
        ),
      ),
      body: StreamBuilder<Map<String, dynamic>?>(
        stream: FirestoreService.watchActiveData(),
        initialData: FirestoreService.latestActiveData,
        builder: (context, snapshot) {
          final data = snapshot.data ?? const <String, dynamic>{};

          final mainText = data['text'] as String? ?? '';
          final archives = FirestoreService.safeParseArchives(data['archives']);

          final combined = [
            mainText,
            ...archives.map((archive) => archive['content'] ?? ''),
          ].join('\n\n');
          if (_scheduleText != combined) {
            _scheduleText = combined;
            _events = buildScheduleEvents(ScheduleParser.parse(combined));
          }
          final alarms = _buildAlarmItems(_now);
          _syncEnabledState(alarms);

          final header = [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const PlanChecklist(),
                    if (Platform.isWindows || Platform.isAndroid)
                      TextButton.icon(
                        icon: Icon(
                          Platform.isWindows
                              ? Icons.language
                              : Icons.apps_outlined,
                        ),
                        label: Text(
                          Platform.isWindows ? '차단할 사이트 설정' : '차단할 앱 선택',
                        ),
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => Platform.isWindows
                              ? const SiteFocusDialog()
                              : const FocusSettingsDialog(),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            _buildInfoCard(),
            if (alarms.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: Text('아직 등록된 알림이 없어요')),
              ),
          ];
          return ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
            itemCount: header.length + alarms.length,
            itemBuilder: (_, index) => index < header.length
                ? header[index]
                : _buildAlarmTile(alarms[index - header.length]),
          );
        },
      ),
    );
  }

  Widget _buildInfoCard() {
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppColors.accentSoft.withValues(alpha: 0.3),
            AppColors.accent.withValues(alpha: 0.15),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.divider),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.notifications_active_outlined,
            size: 28,
            color: AppColors.accent,
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '오늘의 예약 알림',
                  style: TextStyle(
                    color: AppColors.ink,
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  '에디터에서 계획을 입력하면 알림이 자동으로 여기 나타납니다.',
                  style: TextStyle(
                    color: AppColors.textGray,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<_AlarmItem> _buildAlarmItems(DateTime now) {
    _lastRender = now;
    final upcoming = _events.where((e) => e.time.isAfter(now));
    _nextAlarm = upcoming.firstOrNull?.time;
    return upcoming
        .map(
          (e) => _AlarmItem(
            id: e.id,
            time:
                '${e.time.month}/${e.time.day} ${e.time.hour.toString().padLeft(2, '0')}:${e.time.minute.toString().padLeft(2, '0')}',
            label: e.body,
            isDigest: e.isDigest,
          ),
        )
        .toList();
  }

  void _syncEnabledState(List<_AlarmItem> alarms) {
    final validIds = alarms.map((e) => e.id).toSet();
    _alarmEnabled.removeWhere((id, _) => !validIds.contains(id));
    for (final alarm in alarms) {
      _alarmEnabled[alarm.id] = NotificationService.isEnabled(alarm.id);
    }
  }

  Widget _buildAlarmTile(_AlarmItem alarm) {
    final isDigest = alarm.isDigest;
    final isEnabled = _alarmEnabled[alarm.id] ?? true;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: isDigest
            ? AppColors.accent.withValues(alpha: 0.08)
            : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDigest ? AppColors.accentSoft : AppColors.divider,
          width: isDigest ? 1.5 : 1,
        ),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
        leading: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: isDigest
                ? AppColors.accent.withValues(alpha: 0.15)
                : AppColors.panel,
            shape: BoxShape.circle,
          ),
          child: Center(
            child: Text(
              isDigest ? '▤' : '◷',
              style: const TextStyle(fontSize: 20),
            ),
          ),
        ),
        title: Text(
          alarm.time,
          style: TextStyle(
            color: isDigest ? AppColors.accent : AppColors.dateInk,
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
        subtitle: Text(
          alarm.label,
          style: const TextStyle(
            color: AppColors.textDark,
            fontSize: 13,
            height: 1.5,
          ),
        ),
        trailing: Switch(
          value: isEnabled,
          onChanged: (v) async {
            setState(() {
              _alarmEnabled[alarm.id] = v;
            });

            if (!v) {
              await NotificationService.cancelAlarmById(alarm.id);
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('알림을 껐어요: ${alarm.time}'),
                  backgroundColor: AppColors.accent,
                  behavior: SnackBarBehavior.floating,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              );
              return;
            }

            await NotificationService.setAlarmEnabled(alarm.id, true);
            if (!mounted) return;
            setState(() => _alarmEnabled[alarm.id] = true);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Text('알림을 다시 켰어요.'),
                backgroundColor: AppColors.accent,
                behavior: SnackBarBehavior.floating,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            );
          },
          activeThumbColor: AppColors.accent,
        ),
      ),
    );
  }
}

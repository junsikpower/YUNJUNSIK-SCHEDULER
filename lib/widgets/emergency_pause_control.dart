import 'package:flutter/material.dart';

import '../engine/plan_completion.dart';

class EmergencyPauseControl extends StatelessWidget {
  const EmergencyPauseControl({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: PlanCompletion.emergencyPause,
    builder: (context, state, _) {
      if (state == null) return const SizedBox.shrink();
      final remaining = state.remaining;
      final until = state.until;
      if (until != null) {
        final clock = TimeOfDay.fromDateTime(until).format(context);
        return Text('임시 해제 중 · $clock까지 · 남은 $remaining회');
      }
      return TextButton.icon(
        icon: const Icon(Icons.timer_outlined),
        label: Text('20분 임시 해제 · 남은 $remaining회'),
        onPressed: !state.available || remaining == 0
            ? null
            : () async {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (dialog) => AlertDialog(
                    title: const Text('20분 임시 해제'),
                    content: const Text(
                      '이 기기에서 1회를 사용해요. 20분 뒤 기존 차단 규칙이 다시 적용돼요.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialog, false),
                        child: const Text('취소'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(dialog, true),
                        child: const Text('시작'),
                      ),
                    ],
                  ),
                );
                if (confirm != true || !context.mounted) return;
                try {
                  await PlanCompletion.startEmergencyPause();
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('지금은 임시 해제를 시작할 수 없어요.')),
                    );
                  }
                }
              },
      );
    },
  );
}

import 'package:flutter/material.dart';

import '../engine/plan_completion.dart';

class PlanChecklist extends StatelessWidget {
  final DateTime? before;
  const PlanChecklist({super.key, this.before});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: PlanCompletion.checklist,
      builder: (context, rows, _) {
        final limit = before;
        final items = limit == null
            ? rows
            : rows.where((item) => item.time.isBefore(limit)).toList();
        if (limit != null && items.isEmpty) return const SizedBox.shrink();
        final remaining = items.where((item) => !item.done).length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (limit != null) const Divider(height: 28),
            Text('오늘의 계획 완료 체크', style: Theme.of(context).textTheme.titleSmall),
            if (items.isEmpty)
              const Text('아직 체크할 오늘 계획이 없어요. 오늘 계획 시간이 지나면 여기에 표시돼요.')
            else ...[
              Text(remaining == 0 ? '모두 완료했어요.' : '미완료 $remaining개'),
              for (final item in items)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(item.label),
                  value: item.done,
                  onChanged: (value) async {
                    try {
                      await PlanCompletion.setCompleted(item.id, value == true);
                    } catch (_) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('완료 기록을 저장할 수 없어요.')),
                      );
                    }
                  },
                ),
            ],
          ],
        );
      },
    );
  }
}

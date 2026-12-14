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
            Text(
              limit == null ? '계획 완료 현황' : '계획 종료 · 완료 체크',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (limit == null) const Text('완료 여부는 계획 종료 알림에서 변경할 수 있어요.'),
            if (items.isEmpty)
              const Text('시간이 지난 계획이 여기에 표시돼요.')
            else ...[
              Text(remaining == 0 ? '모두 완료했어요.' : '미완료 $remaining개'),
              for (final item in items)
                if (limit == null)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      item.done
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      semanticLabel: item.done ? '완료' : '미완료',
                    ),
                    title: Text(item.label),
                  )
                else
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(item.label),
                    value: item.done,
                    onChanged: (value) async {
                      try {
                        await PlanCompletion.setCompleted(
                          item.id,
                          value == true,
                          reviewAt: limit.subtract(
                            const Duration(milliseconds: 1),
                          ),
                        );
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

import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

class NotebookHeading extends StatelessWidget {
  final String title, subtitle;
  final IconData icon;
  final bool mint;
  const NotebookHeading({
    super.key,
    required this.title,
    required this.subtitle,
    this.icon = Icons.edit_note_rounded,
    this.mint = false,
  });
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
    decoration: BoxDecoration(
      color: mint ? AppColors.mint : AppColors.panel,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
    ),
    child: Row(
      children: [
        Container(
          width: 38,
          height: 42,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(11),
            boxShadow: const [
              BoxShadow(color: AppColors.paperEdge, offset: Offset(0, 3)),
            ],
          ),
          child: Icon(icon, color: AppColors.accent, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: AppColors.ink,
                  fontSize: 15,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(color: AppColors.textGray, fontSize: 11),
              ),
            ],
          ),
        ),
        ...List.generate(
          2,
          (index) => Container(
            margin: const EdgeInsets.only(left: 7),
            width: 7,
            height: 27,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              color: const Color(0xFFB8CBE7),
              border: Border.all(color: Colors.white, width: 1.5),
            ),
          ),
        ),
      ],
    ),
  );
}

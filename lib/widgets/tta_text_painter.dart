import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../engine/schedule_parser.dart';

/// 실시간 파싱 결과를 텍스트에 시각적 효과로 보여주는 엔진
/// - 날짜 제목은 제본 노트의 구분 탭으로 표시
/// - 백틱(```) 구간 → 노란색 박스 하이라이팅
class TtaTextPainter extends StatelessWidget {
  final String text;

  const TtaTextPainter({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) {
      return const SizedBox.shrink();
    }

    final lines = <(String, bool)>[];
    final chunks = text.split('```');
    for (var i = 0; i < chunks.length; i++) {
      for (final line in chunks[i].split('\n')) {
        lines.add((line, i.isOdd));
      }
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: lines.length,
      itemBuilder: (context, index) {
        final (line, memo) = lines[index];
        if (memo) return _buildMemoLine(line);
        if (line.isEmpty) return const SizedBox(height: 16);
        return _isDateLine(line)
            ? _buildDateLine(line)
            : _buildNormalLine(line);
      },
    );
  }

  /// 날짜 줄 판단: 숫자 + 년/월/일 키워드가 함께 있으면 날짜 제목
  bool _isDateLine(String line) {
    return ScheduleParser.isDateLine(line);
  }

  /// Date divider tab.
  Widget _buildDateLine(String line) {
    return Container(
      margin: const EdgeInsets.only(top: 20, bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.mint,
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [
          BoxShadow(color: Color(0xFFAFD4EE), offset: Offset(0, 3)),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              line,
              style: const TextStyle(
                color: AppColors.dateInk,
                fontSize: 17,
                fontWeight: FontWeight.w800,
                height: 1.8,
              ),
            ),
          ),
          const SizedBox(width: 6),
          // Date heading marker.
          const Icon(
            Icons.bookmark_outline_rounded,
            size: 16,
            color: AppColors.dateInk,
          ),
        ],
      ),
    );
  }

  /// 일반 줄 위젯
  Widget _buildNormalLine(String line) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Text(
        line.isEmpty ? ' ' : line,
        style: const TextStyle(
          color: AppColors.textDark,
          fontSize: 15,
          height: 1.75,
        ),
      ),
    );
  }

  /// 메모 블록 안의 줄 위젯 (노란 배경)
  Widget _buildMemoLine(String line) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      decoration: const BoxDecoration(
        color: AppColors.memoHighlight,
        border: Border.symmetric(
          vertical: BorderSide(
            color: AppColors.memoHighlightBorder,
            width: 1.2,
          ),
        ),
      ),
      child: Text(
        line.isEmpty ? ' ' : line,
        style: const TextStyle(
          color: AppColors.textDark,
          fontSize: 15,
          height: 1.75,
        ),
      ),
    );
  }
}

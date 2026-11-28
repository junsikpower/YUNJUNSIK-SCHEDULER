import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../widgets/memo_card.dart';
import '../engine/firestore_service.dart';
import '../engine/schedule_parser.dart';

/// 메모 보드 화면
/// - 메인 에디터에서 ```로 감싼 텍스트들이 날짜별로 정리되어 보임
/// - 실시간으로 Firestore에서 오늘 문서를 감시하여 메모 추출
class MemoBoardScreen extends StatelessWidget {
  const MemoBoardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.panel,
        elevation: 0,
        title: Row(
          children: const [
            Text('📝', style: TextStyle(fontSize: 18)),
            SizedBox(width: 8),
            Text(
              '메모 보드',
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
          final data = snapshot.data;
          if (data == null) return _buildEmptyState();

          final mainText = data['text'] as String? ?? '';
          final archives = FirestoreService.safeParseArchives(data['archives']);

          // 1. 메인 텍스트에서 메모 추출
          final mainPlans = ScheduleParser.parse(mainText);
          final mainMemos = mainPlans
              .where((plan) => plan.memos.isNotEmpty)
              .toList();

          final List<Widget> children = [];

          // 2. 아카이브(보관된 과거 기록) 메모 섹션 (상단 배치, 접었다 펴는 형태)
          if (archives.isNotEmpty) {
            // 메모가 하나라도 들어있는 아카이브만 필터링
            final validArchives = archives.where((archive) {
              final content = archive['content'] ?? '';
              final plans = ScheduleParser.parse(content);
              return plans.any((plan) => plan.memos.isNotEmpty);
            }).toList();

            if (validArchives.isNotEmpty) {
              children.add(
                Container(
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: AppColors.divider),
                    ),
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: validArchives.length,
                    itemBuilder: (context, index) {
                      final archive = validArchives[index];
                      final archiveTitle = archive['title'] ?? '보관된 기록';
                      final archiveContent = archive['content'] ?? '';
                      final archivePlans = ScheduleParser.parse(archiveContent);
                      final archiveMemos = archivePlans
                          .where((plan) => plan.memos.isNotEmpty)
                          .toList();

                      return Theme(
                        data: Theme.of(
                          context,
                        ).copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          key: PageStorageKey(
                            'memo-archive-$index-$archiveTitle',
                          ),
                          collapsedBackgroundColor: AppColors.panel.withValues(
                            alpha: 0.3,
                          ),
                          backgroundColor: AppColors.panel.withValues(
                            alpha: 0.1,
                          ),
                          leading: const Icon(
                            Icons.inventory_2_rounded,
                            color: AppColors.ink,
                            size: 20,
                          ),
                          title: Text(
                            archiveTitle,
                            style: const TextStyle(
                              color: AppColors.textDark,
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                          children: [
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.6),
                                border: Border(
                                  top: BorderSide(color: AppColors.divider),
                                ),
                              ),
                              child: Column(
                                children: archiveMemos.map((plan) {
                                  final dateLabel = plan.dateLabel.isEmpty
                                      ? archiveTitle
                                      : plan.dateLabel;
                                  return MemoCard(
                                    dateLabel: dateLabel,
                                    memos: plan.memos,
                                  );
                                }).toList(),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              );
            }
          }

          // 3. 현재 작성 중인 메모 섹션 (하단 배치)
          if (mainMemos.isNotEmpty) {
            children.add(
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
                child: Row(
                  children: const [
                    Icon(
                      Icons.edit_note_rounded,
                      color: AppColors.ink,
                      size: 18,
                    ),
                    SizedBox(width: 8),
                    Text(
                      '현재 작성 중인 메모',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            );
            children.addAll(
              mainMemos.map((plan) {
                final dateLabel = plan.dateLabel.isEmpty
                    ? '오늘의 메모'
                    : plan.dateLabel;
                return MemoCard(dateLabel: dateLabel, memos: plan.memos);
              }).toList(),
            );
          }

          if (children.isEmpty) {
            return _buildEmptyState();
          }

          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '📝',
            style: TextStyle(
              fontSize: 60,
              color: AppColors.accent.withValues(alpha: 0.25),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            '아직 저장된 메모가 없어요',
            style: TextStyle(
              color: AppColors.textGray,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '에디터에서 ``` 로 메모를 감싸보세요 ',
            style: TextStyle(
              color: AppColors.textGray.withValues(alpha: 0.7),
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/utils/date_time_format.dart';
import 'package:my_home_inventory/features/trash/application/trash_providers.dart';
import 'package:my_home_inventory/features/trash/domain/retention.dart';
import 'package:my_home_inventory/features/trash/domain/trash_repository.dart';

/// 最近刪除頁（`/settings/trash`）：以批次為單位列出軟刪除的節點與物品
/// （DATABASE_DESIGN.md §4.2），每個批次可整批還原。
///
/// * 批次卡片：刪除時間、剩餘天數（保留期 − 已過天數）、「N 件物品 ·
///   M 個容器」與代表性名稱。
/// * 還原前一律確認；成功後 SnackBar「已還原 N 件物品」，批次自清單消失
///   （live query）。
/// * 空狀態「最近刪除是空的」。
/// * 「今天」取自注入時鐘（`clockProvider`），不以 `DateTime.now()`。
final class TrashPage extends ConsumerWidget {
  const TrashPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<DeletedBatchInfo>> batchesAsync = ref.watch(
      deletedBatchesProvider,
    );
    final AsyncValue<void> action = ref.watch(trashActionsProvider);
    ref.listen<AsyncValue<void>>(trashActionsProvider, (
      AsyncValue<void>? previous,
      AsyncValue<void> next,
    ) {
      final Object? error = next.error;
      if (!next.isLoading && error != null && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(trashActionErrorMessage(error))));
      }
    });

    return Scaffold(
      appBar: AppBar(title: const Text('最近刪除')),
      body: batchesAsync.when(
        loading: () => const Center(
          child: CircularProgressIndicator(key: Key('trash_loading')),
        ),
        error: (Object error, StackTrace stackTrace) => const Center(
          child: Text('載入最近刪除失敗，請稍後再試', key: Key('trash_error')),
        ),
        data: (List<DeletedBatchInfo> batches) {
          if (batches.isEmpty) {
            return const _EmptyTrash();
          }
          final DateTime now = ref.watch(clockProvider).now();
          return ListView(
            key: const Key('trash_batch_list'),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '刪除的項目會保留 $kSoftDeleteRetentionDays 天，'
                  '逾期的項目會在下次清理時永久刪除。',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              for (final DeletedBatchInfo batch in batches)
                _BatchCard(
                  key: ValueKey<String>('trash_batch_${batch.batchId}'),
                  batch: batch,
                  remainingDays: remainingRetentionDays(
                    now: now,
                    deletedAt: batch.deletedAt,
                  ),
                  restoring: action.isLoading,
                  onRestore: () => _confirmRestore(context, ref, batch),
                ),
            ],
          );
        },
      ),
    );
  }

  /// 還原前確認；確認後整批還原（節點、物品、批次、媒體與 identifiers），
  /// 成功以 SnackBar 顯示還原的物品數。失敗訊息由 `ref.listen` 呈現。
  Future<void> _confirmRestore(
    BuildContext context,
    WidgetRef ref,
    DeletedBatchInfo batch,
  ) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => _RestoreDialog(batch: batch),
    );
    if (confirmed != true || !context.mounted) {
      return;
    }
    final RestoreResult? result = await ref
        .read(trashActionsProvider.notifier)
        .restoreBatch(batch.batchId);
    if (result == null || !context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已還原 ${result.itemCount} 件物品')));
  }
}

/// 空狀態。
final class _EmptyTrash extends StatelessWidget {
  const _EmptyTrash();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.delete_sweep_outlined,
              size: 48,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              '最近刪除是空的',
              key: const Key('trash_empty'),
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ],
        ),
      ),
    );
  }
}

/// 單一最近刪除批次的卡片。
final class _BatchCard extends StatelessWidget {
  const _BatchCard({
    super.key,
    required this.batch,
    required this.remainingDays,
    required this.restoring,
    required this.onRestore,
  });

  final DeletedBatchInfo batch;

  /// 距離永久清除的剩餘天數（0 = 已逾期，下次清理即清除）。
  final int remainingDays;

  /// 還原動作進行中（停用按鈕）。
  final bool restoring;

  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final TextTheme theme = Theme.of(context).textTheme;
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '刪除於 ${formatDateTimeMinute(batch.deletedAt)}',
              key: Key('trash_batch_deleted_at_${batch.batchId}'),
              style: theme.bodyMedium,
            ),
            const SizedBox(height: 4),
            Text(
              remainingDays > 0 ? '剩餘 $remainingDays 天後永久清除' : '已逾期，下次清理時永久清除',
              key: Key('trash_batch_remaining_${batch.batchId}'),
              style: theme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            Text(
              '${batch.itemCount} 件物品 · ${batch.nodeCount} 個容器',
              key: Key('trash_batch_counts_${batch.batchId}'),
              style: theme.bodyMedium,
            ),
            if (batch.sampleNames.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                // 最多 5 個名稱；還有更多時以「…」表示。
                '${batch.sampleNames.join('、')}'
                '${_hasMoreNames ? '…' : ''}',
                key: Key('trash_batch_samples_${batch.batchId}'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                key: Key('trash_restore_${batch.batchId}'),
                onPressed: restoring ? null : onRestore,
                icon: const Icon(Icons.restore_from_trash_outlined),
                label: const Text('還原'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 名稱數是否超過 sampleNames 上限（節點數＋物品數）。
  bool get _hasMoreNames =>
      batch.nodeCount + batch.itemCount > batch.sampleNames.length;
}

/// 還原確認對話框（說明還原範圍與名稱；預設焦點在取消）。
final class _RestoreDialog extends StatelessWidget {
  const _RestoreDialog({required this.batch});

  final DeletedBatchInfo batch;

  @override
  Widget build(BuildContext context) {
    final StringBuffer content = StringBuffer()
      ..write('將還原 ${batch.itemCount} 件物品與 ${batch.nodeCount} 個容器')
      ..write('（含其批次與附件）至原本位置。');
    if (batch.sampleNames.isNotEmpty) {
      content
        ..write('\n\n')
        ..write(batch.sampleNames.join('、'));
    }
    return AlertDialog(
      key: const Key('trash_restore_dialog'),
      title: const Text('還原此批次？'),
      content: Text(content.toString()),
      actions: <Widget>[
        TextButton(
          key: const Key('trash_restore_cancel'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('trash_restore_confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('還原'),
        ),
      ],
    );
  }
}

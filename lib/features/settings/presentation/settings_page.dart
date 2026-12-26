import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/core/utils/backup_reminder.dart';
import 'package:my_home_inventory/features/settings/application/index_rebuild_provider.dart';
import 'package:my_home_inventory/features/settings/application/maintenance_provider.dart';
import 'package:my_home_inventory/features/settings/presentation/settings_labels.dart';
import 'package:my_home_inventory/features/tags/application/tag_providers.dart';
import 'package:my_home_inventory/features/trash/application/trash_providers.dart';
import 'package:my_home_inventory/features/trash/domain/trash_repository.dart'
    show DeletedBatchInfo;

/// 設定與備份中心（PRD v1.3 §3-8）的 Phase 2 部分：分組清單——
///
/// 1. 提醒設定 → `/settings/reminders`（顯示開啟／關閉與每日 HH:mm）
/// 2. 欄位顯示 → `/settings/fields`（顯示已關閉欄位數）
/// 3. 標籤管理 → `/settings/tags`（顯示標籤數）
/// 4. 最近刪除 → `/settings/trash`（顯示批次數）
/// 5. 資料清理：「立即執行」（確認後 `purgeExpired` + 無引用檔案清理）
///    與最近一次（自動／手動）結果摘要
/// 6. 重建搜尋索引：確認後清空並重建 `items_fts`
/// 7. 本機備份、CSV/Excel 匯出匯入：Phase 4 提供的佔位列
///
/// 備份（P4）、BYOK AI（P3）、語言與主題不在本切片範圍。
final class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 動作失敗（state 轉為 AsyncError）→ SnackBar；成功訊息由各動作的
    // 命令式回傳值觸發。
    ref.listen<AsyncValue<MaintenanceSummary?>>(lastMaintenanceProvider, (
      AsyncValue<MaintenanceSummary?>? previous,
      AsyncValue<MaintenanceSummary?> next,
    ) {
      final Object? error = next.error;
      if (!next.isLoading && error != null && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(maintenanceErrorMessage(error))));
      }
    });
    ref.listen<AsyncValue<void>>(indexRebuildProvider, (
      AsyncValue<void>? previous,
      AsyncValue<void> next,
    ) {
      final Object? error = next.error;
      if (!next.isLoading && error != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(kIndexRebuildFailedMessage)),
        );
      }
    });

    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: ListView(
        key: const Key('settings_list'),
        children: <Widget>[
          const _SectionHeader(title: '一般'),
          _ReminderTile(onTap: () => context.push('/settings/reminders')),
          _FieldVisibilityTile(onTap: () => context.push('/settings/fields')),
          _TagManagementTile(onTap: () => context.push('/settings/tags')),
          _TrashTile(onTap: () => context.push('/settings/trash')),
          const _SectionHeader(title: '資料維護'),
          _MaintenanceTile(
            onRun: () => _confirmAndRunMaintenance(context, ref),
          ),
          _IndexRebuildTile(
            onRebuild: () => _confirmAndRebuildIndex(context, ref),
          ),
          const _SectionHeader(title: '備份與匯出'),
          _BackupTile(onTap: () => context.push('/settings/backup')),
          ListTile(
            key: const Key('settings_tile_export'),
            leading: const Icon(Icons.table_view_outlined),
            title: const Text('CSV/Excel 匯出匯入'),
            subtitle: const Text('CSV 匯出、匯入預覽與重複物品合併'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/settings/export'),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  /// 清理前確認（破壞性操作：說明清除範圍、危險色、預設焦點在取消），
  /// 確認後執行並以 SnackBar 顯示結果。失敗訊息由 `ref.listen` 呈現。
  Future<void> _confirmAndRunMaintenance(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => const _MaintenanceDialog(),
    );
    if (confirmed != true || !context.mounted) {
      return;
    }
    final MaintenanceSummary? summary = await ref
        .read(lastMaintenanceProvider.notifier)
        .runManually();
    if (summary == null || !context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(maintenanceResultLabel(summary))));
  }

  /// 重建索引前確認（可能需要數秒），確認後執行並顯示成功 SnackBar。
  Future<void> _confirmAndRebuildIndex(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => const _IndexRebuildDialog(),
    );
    if (confirmed != true || !context.mounted) {
      return;
    }
    final bool rebuilt = await ref
        .read(indexRebuildProvider.notifier)
        .rebuild();
    if (!rebuilt || !context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已重建搜尋索引')));
  }
}

/// M3 風格的分組標題。
final class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final TextTheme theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        title,
        style: theme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

/// 「提醒設定」列：摘要為開啟／關閉與每日 HH:mm。
final class _ReminderTile extends ConsumerWidget {
  const _ReminderTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String subtitle = ref
        .watch(reminderSettingsProvider)
        .when(
          data: reminderSummaryLabel,
          loading: () => '載入中…',
          error: (Object error, StackTrace stackTrace) => '載入設定失敗',
        );
    return ListTile(
      key: const Key('settings_tile_reminders'),
      leading: const Icon(Icons.notifications_outlined),
      title: const Text('提醒設定'),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

/// 「欄位顯示」列：摘要為已關閉的欄位數。
final class _FieldVisibilityTile extends ConsumerWidget {
  const _FieldVisibilityTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String subtitle = ref
        .watch(fieldVisibilityProvider)
        .when(
          data: fieldVisibilitySummaryLabel,
          loading: () => '載入中…',
          error: (Object error, StackTrace stackTrace) => '載入設定失敗',
        );
    return ListTile(
      key: const Key('settings_tile_fields'),
      leading: const Icon(Icons.tune),
      title: const Text('欄位顯示'),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

/// 「標籤管理」列：摘要為作用中標籤數。
final class _TagManagementTile extends ConsumerWidget {
  const _TagManagementTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<Tag>> tagsAsync = ref.watch(activeTagsProvider);
    final String subtitle = tagsAsync.when(
      data: (List<Tag> tags) => tagCountLabel(tags.length),
      loading: () => '載入中…',
      error: (Object error, StackTrace stackTrace) => '載入標籤失敗',
    );
    return ListTile(
      key: const Key('settings_tile_tags'),
      leading: const Icon(Icons.label_outline),
      title: const Text('標籤管理'),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

/// 「最近刪除」列：摘要為作用中批次數。
final class _TrashTile extends ConsumerWidget {
  const _TrashTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<DeletedBatchInfo>> batchesAsync = ref.watch(
      deletedBatchesProvider,
    );
    final String subtitle = batchesAsync.when(
      data: (List<DeletedBatchInfo> batches) => batchCountLabel(batches.length),
      loading: () => '載入中…',
      error: (Object error, StackTrace stackTrace) => '載入最近刪除失敗',
    );
    return ListTile(
      key: const Key('settings_tile_trash'),
      leading: const Icon(Icons.delete_outline),
      title: const Text('最近刪除'),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

/// 「資料清理」列：「立即執行」鈕（執行中停用並顯示進度）與最近一次結果。
final class _MaintenanceTile extends ConsumerWidget {
  const _MaintenanceTile({required this.onRun});

  final VoidCallback onRun;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<MaintenanceSummary?> maintenance = ref.watch(
      lastMaintenanceProvider,
    );
    final bool running = maintenance.isLoading;
    final String subtitle = maintenance.when(
      data: (MaintenanceSummary? summary) => summary == null
          ? '清除超過 $kSoftDeleteRetentionDays 天的軟刪除項目與無引用檔案；'
                'App 啟動時會自動執行'
          : maintenanceSummaryLabel(summary),
      loading: () => '清理中…',
      error: (Object error, StackTrace stackTrace) => '上次清理未完成',
    );
    return ListTile(
      key: const Key('settings_tile_maintenance'),
      leading: const Icon(Icons.cleaning_services_outlined),
      title: const Text('資料清理'),
      subtitle: Text(subtitle),
      trailing: running
          ? const SizedBox(
              key: Key('settings_maintenance_progress'),
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : FilledButton.tonal(
              key: const Key('settings_maintenance_run'),
              onPressed: onRun,
              child: const Text('立即執行'),
            ),
    );
  }
}

/// 「重建搜尋索引」列：按鈕（執行中停用並顯示進度）。
final class _IndexRebuildTile extends ConsumerWidget {
  const _IndexRebuildTile({required this.onRebuild});

  final VoidCallback onRebuild;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<void> rebuild = ref.watch(indexRebuildProvider);
    final bool running = rebuild.isLoading;
    return ListTile(
      key: const Key('settings_tile_index_rebuild'),
      leading: const Icon(Icons.manage_search),
      title: const Text('重建搜尋索引'),
      subtitle: const Text('搜尋結果異常時使用；可能需要數秒'),
      trailing: running
          ? const SizedBox(
              key: Key('settings_index_rebuild_progress'),
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : FilledButton.tonal(
              key: const Key('settings_index_rebuild_button'),
              onPressed: onRebuild,
              child: const Text('重建'),
            ),
    );
  }
}

/// 「本機備份」列：摘要顯示上次備份時間與 30 天未備份提醒。
final class _BackupTile extends ConsumerWidget {
  const _BackupTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DateTime now = ref.watch(clockProvider).now();
    final String subtitle = ref
        .watch(lastBackupAtProvider)
        .when(
          data: (DateTime? lastBackupAt) =>
              backupReminderLabel(lastBackupAt: lastBackupAt, now: now),
          loading: () => '未加密 ZIP 或密碼加密備份（.mhibkp）',
          error: (Object error, StackTrace stackTrace) => '載入備份狀態失敗',
        );
    return ListTile(
      key: const Key('settings_tile_backup'),
      leading: const Icon(Icons.archive_outlined),
      title: const Text('本機備份'),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

/// 清理確認對話框：說明清除範圍；破壞性按鈕為危險色、預設焦點在取消。
final class _MaintenanceDialog extends StatelessWidget {
  const _MaintenanceDialog();

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return AlertDialog(
      key: const Key('maintenance_confirm_dialog'),
      title: const Text('立即清理資料？'),
      content: Text(
        '將永久刪除超過 $kSoftDeleteRetentionDays 天的軟刪除項目'
        '（容器、物品、批次與附件），並清除已無任何紀錄引用的媒體檔案。'
        '此操作無法復原。',
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('maintenance_cancel'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('maintenance_confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: colors.error,
            foregroundColor: colors.onError,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('立即清理'),
        ),
      ],
    );
  }
}

/// 重建索引確認對話框：提示可能需要數秒；預設焦點在取消。
final class _IndexRebuildDialog extends StatelessWidget {
  const _IndexRebuildDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('index_rebuild_confirm_dialog'),
      title: const Text('重建搜尋索引？'),
      content: const Text(
        '將清空並重建全文搜尋索引，可能需要數秒；'
        '期間搜尋結果可能暫時不完整。物品資料不受影響。',
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('index_rebuild_cancel'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('index_rebuild_confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('重建'),
        ),
      ],
    );
  }
}

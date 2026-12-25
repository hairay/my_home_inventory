import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/widgets/name_dialog.dart'
    show showNodeNameDialog;
import 'package:my_home_inventory/features/tags/application/tag_management_error_messages.dart';
import 'package:my_home_inventory/features/tags/application/tag_providers.dart';

/// 標籤管理頁（`/settings/tags`）：列出全部作用中標籤，每列選單提供
/// 「改名」（對話框）與「刪除」（確認對話框）。
///
/// * 改名：同交易刷新所有帶此標籤物品的 FTS，以新名稱立即搜得到。
/// * 刪除：**不會刪除物品**——標籤軟刪除後 `item_tags` 列保留，但不再
///   顯示於物品上，也不再計入搜尋；對話框明確說明此語意與不可復原。
/// * 動作失敗 → SnackBar（`ref.listen`），不靜默。
final class TagSettingsPage extends ConsumerWidget {
  const TagSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<Tag>> tagsAsync = ref.watch(activeTagsProvider);
    ref.listen<AsyncValue<void>>(tagManagementActionsProvider, (
      AsyncValue<void>? previous,
      AsyncValue<void> next,
    ) {
      final Object? error = next.error;
      if (!next.isLoading && error != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tagManagementErrorMessage(error))),
        );
      }
    });

    return Scaffold(
      appBar: AppBar(title: const Text('標籤管理')),
      body: tagsAsync.when(
        loading: () => const Center(
          child: CircularProgressIndicator(key: Key('tag_settings_loading')),
        ),
        error: (Object error, StackTrace stackTrace) => const Center(
          child: Text('載入標籤失敗，請稍後再試', key: Key('tag_settings_error')),
        ),
        data: (List<Tag> tags) {
          if (tags.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('還沒有標籤', key: Key('tag_settings_empty')),
              ),
            );
          }
          return ListView.builder(
            key: const Key('tag_settings_list'),
            itemCount: tags.length,
            itemBuilder: (BuildContext context, int index) {
              final Tag tag = tags[index];
              return ListTile(
                key: Key('tag_tile_${tag.id}'),
                leading: const Icon(Icons.label_outline),
                title: Text(tag.name, key: Key('tag_name_${tag.id}')),
                trailing: PopupMenuButton<_TagAction>(
                  key: Key('tag_menu_${tag.id}'),
                  tooltip: '標籤操作',
                  onSelected: (_TagAction action) =>
                      _handleAction(context, ref, action, tag),
                  itemBuilder: (BuildContext menuContext) =>
                      <PopupMenuEntry<_TagAction>>[
                        const PopupMenuItem<_TagAction>(
                          key: Key('tag_menu_rename'),
                          value: _TagAction.rename,
                          child: Text('改名'),
                        ),
                        PopupMenuItem<_TagAction>(
                          key: const Key('tag_menu_delete'),
                          value: _TagAction.delete,
                          child: Text(
                            '刪除',
                            style: TextStyle(
                              color: Theme.of(menuContext).colorScheme.error,
                            ),
                          ),
                        ),
                      ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _handleAction(
    BuildContext context,
    WidgetRef ref,
    _TagAction action,
    Tag tag,
  ) async {
    switch (action) {
      case _TagAction.rename:
        await _rename(context, ref, tag);
      case _TagAction.delete:
        await _delete(context, ref, tag);
    }
  }

  /// 改名：對話框預填現名，trim 後空白不可確認；取消或名稱未變更則不
  /// 動作。同名衝突等失敗由 `ref.listen` 以 SnackBar 呈現。
  Future<void> _rename(BuildContext context, WidgetRef ref, Tag tag) async {
    final String? name = await showNodeNameDialog(
      context,
      title: '改名標籤',
      initialName: tag.name,
    );
    if (name == null || name == tag.name || !context.mounted) {
      return;
    }
    await ref.read(tagManagementActionsProvider.notifier).rename(tag.id, name);
  }

  /// 刪除：確認對話框明確說明「刪除標籤不會刪除物品」；破壞性按鈕為
  /// 危險色、預設焦點在取消。
  Future<void> _delete(BuildContext context, WidgetRef ref, Tag tag) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => _DeleteTagDialog(tag: tag),
    );
    if (confirmed != true || !context.mounted) {
      return;
    }
    await ref.read(tagManagementActionsProvider.notifier).delete(tag.id);
  }
}

/// 每列選單的動作。
enum _TagAction { rename, delete }

/// 刪除標籤確認對話框。
final class _DeleteTagDialog extends StatelessWidget {
  const _DeleteTagDialog({required this.tag});

  final Tag tag;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return AlertDialog(
      key: const Key('tag_delete_dialog'),
      title: Text('刪除標籤「${tag.name}」？'),
      content: const Text(
        '刪除標籤不會刪除物品：物品會保留，只是不再帶有這個標籤，'
        '以標籤名稱也搜不到它們。此操作無法復原。',
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('tag_delete_cancel'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('tag_delete_confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: colors.error,
            foregroundColor: colors.onError,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('刪除'),
        ),
      ],
    );
  }
}

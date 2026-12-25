import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';
import 'package:my_home_inventory/core/utils/quantity_format.dart';
import 'package:my_home_inventory/features/items/application/item_actions_provider.dart';
import 'package:my_home_inventory/features/items/application/item_error_messages.dart';
import 'package:my_home_inventory/features/items/application/item_providers.dart';
import 'package:my_home_inventory/features/items/presentation/inventory_log_list.dart';
import 'package:my_home_inventory/features/items/presentation/item_edit_sheet.dart';
import 'package:my_home_inventory/features/items/presentation/lot_list.dart';
import 'package:my_home_inventory/features/items/presentation/tag_manager_sheet.dart';
import 'package:my_home_inventory/features/settings/presentation/field_visibility_sheet.dart';
import 'package:my_home_inventory/features/spaces/presentation/node_picker_sheet.dart';
import 'package:my_home_inventory/features/tags/application/tag_actions_provider.dart';

/// 物品詳情與編輯頁（PRD §3 頁面 6）：標頭（名稱、位置麵包屑、總量、
/// 標籤）、多批次效期清單、動態欄位開關控制的欄位區、異動紀錄，以及
/// AppBar 的編輯／欄位顯示／搬移／軟刪除。照片輪播、附件、物品回憶與
/// 分享屬 Phase 3，本頁不含。
///
/// 所有資料與動作皆經 application 層 provider；動態欄位（TC-UI-01）
/// 以 `fieldVisibilityProvider` 控制顯示——隱藏欄位不刪除已存值。
final class ItemDetailPage extends ConsumerWidget {
  const ItemDetailPage({super.key, required this.itemId});

  /// 物品 id。
  final String itemId;

  /// 軟刪除／搬移成功後返回上一頁；直接以路由開啟（無上一頁）時回首頁。
  void _popOrGoHome(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 動作失敗（itemActions／tagActions）一律以 SnackBar 呈現，不靜默。
    ref.listen(itemActionsProvider, (
      AsyncValue<void>? previous,
      AsyncValue<void> next,
    ) {
      next.whenOrNull(
        error: (Object error, StackTrace stackTrace) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(itemActionErrorMessage(error))),
          );
        },
      );
    });
    ref.listen(tagActionsProvider, (
      AsyncValue<void>? previous,
      AsyncValue<void> next,
    ) {
      next.whenOrNull(
        error: (Object error, StackTrace stackTrace) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(itemActionErrorMessage(error))),
          );
        },
      );
    });

    final AsyncValue<Item?> itemAsync = ref.watch(itemProvider(itemId));
    final Item? item = itemAsync.value;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          item?.name ?? '物品詳情',
          key: const Key('item_detail_title'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: <Widget>[
          if (item != null) ...<Widget>[
            IconButton(
              key: const Key('item_edit_button'),
              tooltip: '編輯',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => showItemEditSheet(context, item: item),
            ),
            IconButton(
              key: const Key('item_field_visibility_button'),
              tooltip: '欄位顯示',
              icon: const Icon(Icons.tune),
              onPressed: () => showFieldVisibilitySheet(context),
            ),
            _ItemOverflowMenu(item: item, popOrGoHome: _popOrGoHome),
            const SizedBox(width: 4),
          ],
        ],
      ),
      body: itemAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) =>
            _ErrorState(onRetry: () => ref.invalidate(itemProvider(itemId))),
        data: (Item? item) {
          if (item == null) {
            return const _MissingItemState();
          }
          return _ItemBody(
            itemId: itemId,
            item: item,
            popOrGoHome: _popOrGoHome,
          );
        },
      ),
    );
  }
}

/// 溢位選單：搬移（位置選擇器）與軟刪除（確認對話框）。
final class _ItemOverflowMenu extends ConsumerWidget {
  const _ItemOverflowMenu({required this.item, required this.popOrGoHome});

  final Item item;

  final void Function(BuildContext context) popOrGoHome;

  /// 搬移候選：以空字串呼叫 `showNodePickerSheet`
  /// （`listMoveTargets('')` 不排除任何子樹——子容器等合法目標完整
  /// 保留），並以 `hiddenNodeIds` 只隱藏「物品目前所在節點」（選回原
  /// 節點是 no-op，不應出現「已搬移」的成功回饋）。
  Future<void> _move(BuildContext context, WidgetRef ref) async {
    // messenger 於 await 前取得：不受 picker 關閉／頁面重建影響。
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final Node? target = await showNodePickerSheet(
      context,
      excludingSubtreeOf: '',
      title: '搬移到',
      hiddenNodeIds: <String>{item.nodeId},
    );
    if (target == null || !context.mounted) {
      return;
    }
    final ProviderContainer container = ProviderScope.containerOf(
      context,
      listen: false,
    );
    final bool moved = await container
        .read(itemActionsProvider.notifier)
        .moveItem(item.id, target.id);
    if (moved) {
      messenger.showSnackBar(
        SnackBar(
          key: const Key('item_moved_snackbar'),
          content: Text('已搬移至「${target.name}」'),
        ),
      );
    }
  }

  /// 軟刪除：確認對話框（危險色、取消 autofocus）→ `softDeleteItem` →
  /// 成功後返回上一頁並顯示 SnackBar。
  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    // messenger 與 container 於 await 前取得（對話框關閉／頁面 pop 後
    // 仍可顯示 SnackBar）。
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final ProviderContainer container = ProviderScope.containerOf(
      context,
      listen: false,
    );
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => _DeleteItemDialog(item: item),
    );
    if (confirmed != true) {
      return;
    }
    final bool deleted = await container
        .read(itemActionsProvider.notifier)
        .softDeleteItem(item.id);
    if (deleted && context.mounted) {
      popOrGoHome(context);
    }
    if (deleted) {
      messenger.showSnackBar(
        const SnackBar(
          key: Key('item_deleted_snackbar'),
          content: Text('已移至最近刪除'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<String>(
      key: const Key('item_overflow_menu'),
      tooltip: '物品動作',
      itemBuilder: (BuildContext menuContext) => <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'move',
          key: const Key('menu_move_item'),
          child: Row(
            children: const <Widget>[
              Icon(Icons.drive_file_move_outlined, size: 18),
              SizedBox(width: 8),
              Text('搬移'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'delete',
          key: const Key('menu_delete_item'),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.delete_outline,
                size: 18,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(width: 8),
              Text(
                '刪除',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ),
        ),
      ],
      onSelected: (String action) {
        switch (action) {
          case 'move':
            _move(context, ref);
          case 'delete':
            _delete(context, ref);
        }
      },
    );
  }
}

/// 軟刪除確認對話框：危險色刪除鍵、預設焦點在「取消」（Enter 不會誤
/// 觸刪除），說明 30 天內可從最近刪除還原。
final class _DeleteItemDialog extends StatelessWidget {
  const _DeleteItemDialog({required this.item});

  final Item item;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return AlertDialog(
      key: const Key('item_delete_dialog'),
      title: Text('刪除「${item.name}」？'),
      content: Text(
        '將刪除此物品與其全部批次。'
        '可於 $kSoftDeleteRetentionDays 天內從最近刪除還原。',
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('item_delete_cancel'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('item_delete_confirm'),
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

/// 頁面主體：標頭、批次區、欄位區、異動紀錄區。
final class _ItemBody extends ConsumerWidget {
  const _ItemBody({
    required this.itemId,
    required this.item,
    required this.popOrGoHome,
  });

  final String itemId;
  final Item item;
  final void Function(BuildContext context) popOrGoHome;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final FieldVisibility visibility =
        ref.watch(fieldVisibilityProvider).value ?? FieldVisibility.fallback;
    final AsyncValue<List<ItemLot>> lotsAsync = ref.watch(
      itemLotsProvider(itemId),
    );
    final AsyncValue<List<Tag>> tagsAsync = ref.watch(itemTagsProvider(itemId));
    final AsyncValue<String> breadcrumbAsync = ref.watch(
      itemBreadcrumbProvider(itemId),
    );
    // 時鐘由 provider 注入：測試以 FixedClock 取得與種子資料一致的「今天」。
    final DateTime now = ref.watch(clockProvider).now();
    final double totalQuantity = (lotsAsync.value ?? const <ItemLot>[]).fold(
      0.0,
      (double sum, ItemLot lot) => sum + lot.quantity,
    );
    final List<Tag> tags = tagsAsync.value ?? const <Tag>[];

    return ListView(
      key: const Key('item_detail_body'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        // 標頭：麵包屑、總量、標籤。
        Text(
          breadcrumbAsync.value ?? '',
          key: const Key('item_breadcrumb'),
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 4),
        Text(
          '${formatQuantity(totalQuantity)} ${item.unit ?? '件'}',
          key: const Key('item_total_quantity'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        if (visibility.tags) ...<Widget>[
          const SizedBox(height: 8),
          _TagChips(itemId: itemId, tags: tags),
        ],
        const SizedBox(height: 12),
        _SectionHeader(label: '批次'),
        LotList(
          itemId: itemId,
          unit: item.unit,
          now: now,
          remindDaysBefore: item.remindDaysBefore,
          allowLotEdit: true,
        ),
        const SizedBox(height: 12),
        _SectionHeader(label: '欄位'),
        _FieldsSection(item: item, visibility: visibility),
        const SizedBox(height: 12),
        _SectionHeader(label: '異動紀錄'),
        InventoryLogList(itemId: itemId),
      ],
    );
  }
}

/// 標籤 chips：既有標籤＋「管理標籤」入口（[showTagManagerSheet]）。
final class _TagChips extends ConsumerWidget {
  const _TagChips({required this.itemId, required this.tags});

  final String itemId;
  final List<Tag> tags;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Wrap(
      key: const Key('item_tag_wrap'),
      spacing: 6,
      runSpacing: 4,
      children: <Widget>[
        for (final Tag tag in tags)
          Chip(
            key: Key('item_tag_chip_${tag.id}'),
            label: Text(tag.name),
            visualDensity: VisualDensity.compact,
          ),
        ActionChip(
          key: const Key('item_tags_manage_button'),
          label: const Text('管理標籤'),
          avatar: const Icon(Icons.sell_outlined, size: 16),
          visualDensity: VisualDensity.compact,
          onPressed: () => showTagManagerSheet(context, itemId: itemId),
        ),
      ],
    );
  }
}

/// 區塊標題。
final class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(
        label,
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(color: Theme.of(context).colorScheme.primary),
      ),
    );
  }
}

/// 欄位區：依 [FieldVisibility] 顯示備註、條碼、單位、低庫存門檻、提醒
/// 天數、保固期、網址與借出對象／日期（單位無開關、一律顯示；借出日期
/// 隨「借出對象」開關）。**隱藏欄位整列不渲染**，已存值不受影響。
final class _FieldsSection extends StatelessWidget {
  const _FieldsSection({required this.item, required this.visibility});

  final Item item;
  final FieldVisibility visibility;

  @override
  Widget build(BuildContext context) {
    final DateTime? warranty = tryParseIsoDateLenient(item.warrantyDate);
    final DateTime? loanedDate = tryParseIsoDateLenient(item.loanedDate);
    return Column(
      key: const Key('item_fields_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (visibility.notes)
          _FieldRow(
            rowKey: const Key('item_field_notes'),
            label: '備註',
            value: item.notes ?? '（未設定）',
            valueKey: const Key('item_field_value_notes'),
          ),
        if (visibility.barcode)
          _FieldRow(
            rowKey: const Key('item_field_barcode'),
            label: '條碼',
            value: item.barcode ?? '（未設定）',
            valueKey: const Key('item_field_value_barcode'),
          ),
        _FieldRow(
          rowKey: const Key('item_field_unit'),
          label: '單位',
          value: item.unit ?? '（未設定）',
          valueKey: const Key('item_field_value_unit'),
        ),
        if (visibility.minQuantity)
          _FieldRow(
            rowKey: const Key('item_field_min_quantity'),
            label: '低庫存門檻',
            value: item.minQuantity == null
                ? '（未設定）'
                : formatQuantity(item.minQuantity!),
            valueKey: const Key('item_field_value_min_quantity'),
          ),
        if (visibility.remindDaysBefore)
          _FieldRow(
            rowKey: const Key('item_field_remind_days'),
            label: '提醒天數',
            value: item.remindDaysBefore == null
                ? '（未設定）'
                : '${item.remindDaysBefore} 天',
            valueKey: const Key('item_field_value_remind_days'),
          ),
        if (visibility.warrantyDate)
          _FieldRow(
            rowKey: const Key('item_field_warranty_date'),
            label: '保固期',
            value: warranty == null ? '（未設定）' : formatIsoDate(warranty),
            valueKey: const Key('item_field_value_warranty_date'),
          ),
        if (visibility.url)
          _FieldRow(
            rowKey: const Key('item_field_url'),
            label: '網址',
            value: item.url ?? '（未設定）',
            valueKey: const Key('item_field_value_url'),
          ),
        if (visibility.loanedTo) ...<Widget>[
          _FieldRow(
            rowKey: const Key('item_field_loaned_to'),
            label: '借出對象',
            value: item.loanedTo ?? '（未設定）',
            valueKey: const Key('item_field_value_loaned_to'),
          ),
          _FieldRow(
            rowKey: const Key('item_field_loaned_date'),
            label: '借出日期',
            value: loanedDate == null ? '（未設定）' : formatIsoDate(loanedDate),
            valueKey: const Key('item_field_value_loaned_date'),
          ),
        ],
      ],
    );
  }
}

/// 單一欄位列：標籤＋值。
final class _FieldRow extends StatelessWidget {
  const _FieldRow({
    required this.rowKey,
    required this.label,
    required this.value,
    required this.valueKey,
  });

  final Key rowKey;
  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: rowKey,
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(value, key: valueKey, softWrap: true)),
        ],
      ),
    );
  }
}

/// 載入失敗狀態：說明＋重試。
final class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        key: const Key('item_error_state'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.error_outline, size: 48),
          const SizedBox(height: 12),
          const Text('載入物品失敗'),
          const SizedBox(height: 16),
          FilledButton(onPressed: onRetry, child: const Text('重試')),
        ],
      ),
    );
  }
}

/// 物品不存在（或已軟刪除）狀態：提供「返回」按鈕（深連結／已刪除物品
/// 的導航出路；軟刪除後 `watchItem` 發出 null 亦落入此狀態）。
final class _MissingItemState extends ConsumerWidget {
  const _MissingItemState();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void popOrGoHome() {
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/home');
      }
    }

    return Center(
      child: Column(
        key: const Key('item_missing_state'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.inventory_2_outlined, size: 48),
          const SizedBox(height: 12),
          const Text('找不到這個物品，可能已被刪除'),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('item_missing_back'),
            onPressed: popOrGoHome,
            child: const Text('返回'),
          ),
        ],
      ),
    );
  }
}

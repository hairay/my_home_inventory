import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/search/application/search_providers.dart';
import 'package:my_home_inventory/features/search/domain/item_filter.dart';
import 'package:my_home_inventory/features/spaces/application/move_target.dart';
import 'package:my_home_inventory/features/spaces/presentation/node_picker_sheet.dart';
import 'package:my_home_inventory/features/tags/application/tag_providers.dart'
    show activeTagsProvider;

/// 開啟搜尋篩選面板（modal bottom sheet；PRD §3 頁面 7）。
///
/// 條件變更**即時**寫入 `itemFilterProvider`（與結果頁同步）；「套用」
/// 僅關閉面板，「清除全部」重設所有條件（面板維持開啟，可繼續調整）。
Future<void> showSearchFilterPanel(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext sheetContext) => const SearchFilterPanel(),
  );
}

/// 篩選面板：位置（「全部」或選一個節點＝其子樹）、到期狀態（三選一）、
/// 低庫存開關與標籤多選（any-of）。
final class SearchFilterPanel extends ConsumerWidget {
  const SearchFilterPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ItemFilter filter = ref.watch(itemFilterProvider);
    final AsyncValue<List<Tag>> tagsAsync = ref.watch(activeTagsProvider);
    final AsyncValue<List<MoveTarget>> targetsAsync = ref.watch(
      filterLocationTargetsProvider,
    );

    return SafeArea(
      child: Column(
        key: const Key('filter_panel'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '篩選條件',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  key: const Key('filter_panel_close'),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                  tooltip: '關閉',
                ),
              ],
            ),
          ),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _LocationRow(filter: filter, targets: targetsAsync),
                    const SizedBox(height: 8),
                    Text('到期狀態', style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Wrap(
                      key: const Key('filter_expiry_chips'),
                      spacing: 8,
                      children: <Widget>[
                        ChoiceChip(
                          key: const Key('filter_expiry_any'),
                          label: const Text('全部'),
                          selected: filter.expiry == ExpiryFilter.any,
                          onSelected: (bool selected) {
                            if (selected) {
                              ref
                                  .read(itemFilterProvider.notifier)
                                  .setExpiry(ExpiryFilter.any);
                            }
                          },
                        ),
                        ChoiceChip(
                          key: const Key('filter_expiry_expired'),
                          label: const Text('已過期'),
                          selected: filter.expiry == ExpiryFilter.expired,
                          onSelected: (bool selected) {
                            if (selected) {
                              ref
                                  .read(itemFilterProvider.notifier)
                                  .setExpiry(ExpiryFilter.expired);
                            }
                          },
                        ),
                        ChoiceChip(
                          key: const Key('filter_expiry_expiring_soon'),
                          label: const Text('快到期'),
                          selected: filter.expiry == ExpiryFilter.expiringSoon,
                          onSelected: (bool selected) {
                            if (selected) {
                              ref
                                  .read(itemFilterProvider.notifier)
                                  .setExpiry(ExpiryFilter.expiringSoon);
                            }
                          },
                        ),
                      ],
                    ),
                    SwitchListTile(
                      key: const Key('filter_low_stock_switch'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('只顯示低庫存'),
                      value: filter.lowStockOnly,
                      onChanged: (bool value) => ref
                          .read(itemFilterProvider.notifier)
                          .toggleLowStock(),
                    ),
                    Text('標籤', style: Theme.of(context).textTheme.titleSmall),
                    _TagSection(filter: filter, tagsAsync: tagsAsync),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Row(
              children: <Widget>[
                TextButton(
                  key: const Key('filter_clear_all'),
                  onPressed: () =>
                      ref.read(itemFilterProvider.notifier).clear(),
                  child: const Text('清除全部'),
                ),
                const Spacer(),
                FilledButton(
                  key: const Key('filter_apply'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('套用'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 位置列：顯示目前篩選（全部／節點名稱）；點擊開啟位置選擇器
/// （節點子樹含本身），已選擇時提供清除鈕。
final class _LocationRow extends ConsumerWidget {
  const _LocationRow({required this.filter, required this.targets});

  final ItemFilter filter;
  final AsyncValue<List<MoveTarget>> targets;

  String _label() {
    final String? nodeId = filter.locationNodeId;
    if (nodeId == null) {
      return '全部';
    }
    final List<MoveTarget>? data = targets.value;
    if (data != null) {
      for (final MoveTarget target in data) {
        if (target.node.id == nodeId) {
          return target.node.name;
        }
      }
    }
    return '已選擇的位置';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      key: const Key('filter_location_row'),
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.place_outlined),
      title: const Text('位置'),
      subtitle: Text(_label()),
      trailing: filter.locationNodeId != null
          ? IconButton(
              key: const Key('filter_location_clear'),
              icon: const Icon(Icons.close),
              tooltip: '清除位置',
              onPressed: () =>
                  ref.read(itemFilterProvider.notifier).setLocation(null),
            )
          : null,
      onTap: () async {
        final Node? picked = await showNodePickerSheet(
          context,
          excludingSubtreeOf: '',
          title: '選擇位置篩選（含其子層）',
        );
        if (picked != null) {
          ref.read(itemFilterProvider.notifier).setLocation(picked.id);
        }
      },
    );
  }
}

/// 標籤多選區（FilterChip；any-of）。
final class _TagSection extends ConsumerWidget {
  const _TagSection({required this.filter, required this.tagsAsync});

  final ItemFilter filter;
  final AsyncValue<List<Tag>> tagsAsync;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return tagsAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: CircularProgressIndicator(key: Key('filter_tags_loading')),
        ),
      ),
      error: (Object error, StackTrace stackTrace) => const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text('標籤載入失敗', key: Key('filter_tags_error')),
      ),
      data: (List<Tag> tags) {
        if (tags.isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('沒有標籤', key: Key('filter_tags_empty')),
          );
        }
        return Wrap(
          key: const Key('filter_tag_chips'),
          spacing: 8,
          children: <Widget>[
            for (final Tag tag in tags)
              FilterChip(
                key: Key('filter_tag_chip_${tag.id}'),
                label: Text(tag.name),
                selected: filter.tagIds.contains(tag.id),
                onSelected: (bool selected) =>
                    ref.read(itemFilterProvider.notifier).toggleTag(tag.id),
              ),
          ],
        );
      },
    );
  }
}

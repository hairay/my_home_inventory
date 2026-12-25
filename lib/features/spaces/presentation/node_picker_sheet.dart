import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/spaces/application/move_target.dart';
import 'package:my_home_inventory/features/spaces/application/spaces_providers.dart';
import 'package:my_home_inventory/features/spaces/presentation/space_template.dart';

/// 通用位置選擇器：列出 [excludingSubtreeOf] 以外所有作用中節點
/// （依所屬空間分組、顯示麵包屑），供搬移／刪除前「先搬到其他位置」
/// 重用。選擇後回傳 [Node]；取消（關閉或右上 ✕）回傳 null。
///
/// [hiddenNodeIds] 為**顯示層過濾**：命中的節點不列於選單（不影響
/// 查詢本身）。物品搬移以它隱藏「物品目前所在節點」——不可用
/// [excludingSubtreeOf] 達成（那會連合法的子容器一起藏掉）。
Future<Node?> showNodePickerSheet(
  BuildContext context, {
  required String excludingSubtreeOf,
  required String title,
  Set<String> hiddenNodeIds = const <String>{},
}) {
  return showModalBottomSheet<Node>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext sheetContext) => _NodePickerSheet(
      excludingSubtreeOf: excludingSubtreeOf,
      title: title,
      hiddenNodeIds: hiddenNodeIds,
    ),
  );
}

final class _NodePickerSheet extends ConsumerWidget {
  const _NodePickerSheet({
    required this.excludingSubtreeOf,
    required this.title,
    this.hiddenNodeIds = const <String>{},
  });

  final String excludingSubtreeOf;
  final String title;

  /// 不顯示於選單的節點 id（顯示層過濾，見 [showNodePickerSheet]）。
  final Set<String> hiddenNodeIds;

  /// 依麵包屑第一段（所屬空間）分組；保持 moveTargetsProvider 的排序。
  /// 麵包屑為空（祖先鏈斷裂）時以節點自身名稱為組名。
  Map<String, List<MoveTarget>> _groupBySpace(List<MoveTarget> targets) {
    final Map<String, List<MoveTarget>> groups = <String, List<MoveTarget>>{};
    for (final MoveTarget target in targets) {
      final String rootName = target.breadcrumb.split(' / ').first;
      groups
          .putIfAbsent(
            rootName.isEmpty ? target.node.name : rootName,
            () => <MoveTarget>[],
          )
          .add(target);
    }
    return groups;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<MoveTarget>> targetsAsync = ref.watch(
      moveTargetsProvider(excludingSubtreeOf),
    );
    return SafeArea(
      child: Column(
        key: const Key('node_picker_sheet'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  key: const Key('node_picker_cancel'),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                  tooltip: '取消',
                ),
              ],
            ),
          ),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420),
              child: targetsAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(32),
                  child: CircularProgressIndicator(),
                ),
                error: (Object error, StackTrace stackTrace) => Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    '載入位置清單失敗，請關閉後再試',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                data: (List<MoveTarget> targets) {
                  // 顯示層過濾（hiddenNodeIds）：只從選單隱藏，不改變
                  // 查詢結果本身。
                  final List<MoveTarget> visible = targets
                      .where(
                        (MoveTarget target) =>
                            !hiddenNodeIds.contains(target.node.id),
                      )
                      .toList(growable: false);
                  if (visible.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        '沒有可選擇的位置',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    );
                  }
                  return ListView(
                    shrinkWrap: true,
                    children: <Widget>[
                      for (final MapEntry<String, List<MoveTarget>> entry
                          in _groupBySpace(visible).entries) ...<Widget>[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                          child: Text(
                            entry.key,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                          ),
                        ),
                        for (final MoveTarget target in entry.value)
                          ListTile(
                            key: Key('node_picker_option_${target.node.id}'),
                            leading: Icon(
                              resolveNodeIcon(target.node),
                              color: resolveNodeColor(target.node),
                            ),
                            title: Text(target.node.name),
                            subtitle: target.breadcrumb.isEmpty
                                ? null
                                : Text(
                                    target.breadcrumb,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                            onTap: () => Navigator.of(context).pop(target.node),
                          ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

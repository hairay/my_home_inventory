import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/spaces/application/move_target.dart';
import 'package:my_home_inventory/features/spaces/data/node_repository_providers.dart';
import 'package:my_home_inventory/features/spaces/domain/node_repository.dart';

/// 根層空間清單（live query；`sort_order, name` 排序）。
final spacesProvider = StreamProvider<List<Node>>((Ref ref) {
  return ref.watch(nodeRepositoryProvider).watchSpaces();
});

/// [nodeId] 子樹內（含巢狀）作用中物品數；資料變動後自動發出新值。
final subtreeItemCountProvider = StreamProvider.autoDispose.family<int, String>(
  (Ref ref, String nodeId) {
    return ref.watch(nodeRepositoryProvider).watchSubtreeItemCount(nodeId);
  },
);

/// [nodeId] 直接子層中的作用中容器數（總覽卡片的「M 個容器」）。
final childContainerCountProvider = StreamProvider.autoDispose
    .family<int, String>((Ref ref, String nodeId) {
      return ref
          .watch(nodeRepositoryProvider)
          .watchActiveChildren(nodeId)
          .map(
            (List<Node> children) => children
                .where(
                  (Node child) =>
                      child.nodeType == NodeType.container.storageValue,
                )
                .length,
          );
    });

/// [nodeId] 可搬入的位置清單（排除自己與子孫），附帶麵包屑。
final moveTargetsProvider = FutureProvider.autoDispose
    .family<List<MoveTarget>, String>((Ref ref, String nodeId) async {
      final NodeRepository repository = ref.watch(nodeRepositoryProvider);
      final List<Node> nodes = await repository.listMoveTargets(nodeId);
      final List<MoveTarget> targets = <MoveTarget>[];
      for (final Node node in nodes) {
        targets.add(
          MoveTarget(
            node: node,
            breadcrumb: await repository.getBreadcrumb(node.id),
          ),
        );
      }
      return targets;
    });

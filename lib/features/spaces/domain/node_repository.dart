import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';

/// Repository contract for spaces and nested containers.
///
/// Per the Phase 1 design decision the interface returns Drift data classes
/// ([Node]) directly; a separate domain entity layer is only introduced when
/// a feature actually needs one.
abstract class NodeRepository {
  /// Creates a root-level space (`parent_id` NULL,
  /// `material_path = '/<id>/'`).
  ///
  /// [iconName] and [colorHex] are optional overrides of the template's
  /// default icon and color (`nodes.icon_name` / `nodes.color_hex`).
  Future<Node> createSpace(
    String name,
    TemplateType templateType, {
    String? iconName,
    String? colorHex,
  });

  /// Creates a container below the active node [parentId]
  /// (`material_path = parent.material_path + '<id>/'`).
  ///
  /// [iconName] and [colorHex] are optional overrides of the template's
  /// default icon and color (`nodes.icon_name` / `nodes.color_hex`).
  Future<Node> createContainer(
    String parentId,
    String name,
    TemplateType templateType, {
    int sortOrder = 0,
    String? iconName,
    String? colorHex,
  });

  /// Returns the active node with [id], or null when it is missing or
  /// soft-deleted.
  Future<Node?> getNode(String id);

  /// Lists the active children of [parentId]; null means root level (spaces).
  Future<List<Node>> listActiveChildren(String? parentId);

  /// Live query of root-level active nodes (spaces), ordered by `sort_order,
  /// name`.
  Stream<List<Node>> watchSpaces();

  /// Live query of the active children of [parentId]; null means root level
  /// (spaces), same ordering as [watchSpaces].
  Stream<List<Node>> watchActiveChildren(String? parentId);

  /// Live query of the active node with [id]; emits null when it is missing
  /// or soft-deleted.
  Stream<Node?> watchNode(String id);

  /// Moves [nodeId] below [newParentId] (null = root) and rewrites the
  /// `material_path` of the whole subtree, following the cycle-safe algorithm
  /// in DATABASE_DESIGN.md §4.1. The FTS location paths of affected items are
  /// refreshed in the same transaction.
  Future<void> moveNode(String nodeId, String? newParentId);

  /// Renames [nodeId] and refreshes the FTS location breadcrumbs of its
  /// subtree in the same transaction.
  Future<void> renameNode(String nodeId, String name);

  /// Live query of the number of active items inside the subtree of [nodeId]
  /// (nested containers included). Emits a new value whenever items or nodes
  /// change.
  Stream<int> watchSubtreeItemCount(String nodeId);

  /// Lists every active node (spaces and containers) that [nodeId] could be
  /// moved or its items moved into: itself and its descendants are excluded
  /// via a `material_path` prefix comparison (`substr`, never `LIKE` so that
  /// `_` and `%` stay plain text). Ordered by the owning space's `sort_order`
  /// and name, then by path.
  ///
  /// 特例：[nodeId] 為**空字串**時不排除任何子樹——回傳全部作用中節點
  /// （物品搬移的候選清單：物品沒有子樹概念，位置選擇器以此列出所有
  /// 節點；搬回物品目前所在節點為 repository 端的 no-op）。此時不執行
  /// 節點存在性檢查。
  ///
  /// Throws [EntityNotFoundException] when [nodeId] is missing or
  /// soft-deleted (except for the empty id above).
  Future<List<Node>> listMoveTargets(String nodeId);

  /// Returns the root-to-node breadcrumb of [nodeId]
  /// (e.g. `書房 / 書櫃 / 相簿`); an empty string when the node is missing,
  /// soft-deleted or its ancestor chain is broken.
  Future<String> getBreadcrumb(String nodeId);

  /// Returns the root-to-node ancestor chain of [nodeId] **including the
  /// node itself**, read from the segments of its `material_path`
  /// (`/<root>/…/<nodeId>/`), root first. Every node in the chain must be
  /// active, connected (each level's parent is the previous one) and the
  /// chain must start at a root (null parent); a missing, soft-deleted or
  /// chain-broken [nodeId] yields an empty list — the same rules as
  /// [getBreadcrumb]. This method never throws for missing nodes.
  Future<List<Node>> getAncestors(String nodeId);

  /// Moves every active item inside the subtree of [fromNodeId] into
  /// [toNodeId] (flattened into the target node), in one transaction.
  ///
  /// Each moved item gets a `MOVE` audit log (`from_node_id` = its original
  /// node, `to_node_id` = the target) and an FTS refresh. Returns the number
  /// of moved items (0 when the subtree holds no items).
  ///
  /// Both nodes must exist and be active ([EntityNotFoundException]); the
  /// target must not lie inside the source subtree
  /// ([InvalidMoveException] — it is about to be deleted).
  Future<int> moveItemsAway({
    required String fromNodeId,
    required String toNodeId,
  });
}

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
  Future<Node> createSpace(String name, TemplateType templateType);

  /// Creates a container below the active node [parentId]
  /// (`material_path = parent.material_path + '<id>/'`).
  Future<Node> createContainer(
    String parentId,
    String name,
    TemplateType templateType, {
    int sortOrder = 0,
  });

  /// Returns the active node with [id], or null when it is missing or
  /// soft-deleted.
  Future<Node?> getNode(String id);

  /// Lists the active children of [parentId]; null means root level (spaces).
  Future<List<Node>> listActiveChildren(String? parentId);

  /// Moves [nodeId] below [newParentId] (null = root) and rewrites the
  /// `material_path` of the whole subtree, following the cycle-safe algorithm
  /// in DATABASE_DESIGN.md §4.1. The FTS location paths of affected items are
  /// refreshed in the same transaction.
  Future<void> moveNode(String nodeId, String? newParentId);

  /// Renames [nodeId] and refreshes the FTS location breadcrumbs of its
  /// subtree in the same transaction.
  Future<void> renameNode(String nodeId, String name);
}

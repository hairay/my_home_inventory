import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/utils/clock.dart';

import '../domain/node_repository.dart';

/// Drift-backed [NodeRepository].
///
/// Every mutation runs in a single transaction; the prefix rewrites use
/// `substr(material_path, 1, length(?)) = ?` (never `LIKE`) so `_` and `%`
/// inside ids stay plain text.
class DriftNodeRepository implements NodeRepository {
  DriftNodeRepository(this._db, {Clock? clock})
    : _clock = clock ?? const SystemClock();

  final AppDatabase _db;
  final Clock _clock;
  static const Uuid _uuid = Uuid();

  @override
  Future<Node> createSpace(String name, TemplateType templateType) async {
    final trimmedName = _requireTrimmedName(name);
    final id = _uuid.v4();
    final now = _clock.now().millisecondsSinceEpoch;
    return _db.transaction(() async {
      await _db
          .into(_db.nodes)
          .insert(
            NodesCompanion.insert(
              id: id,
              name: trimmedName,
              nodeType: NodeType.space.storageValue,
              templateType: templateType.storageValue,
              materialPath: '/$id/',
              updatedAt: now,
            ),
          );
      return _requireNodeRow(id);
    });
  }

  @override
  Future<Node> createContainer(
    String parentId,
    String name,
    TemplateType templateType, {
    int sortOrder = 0,
  }) async {
    final trimmedName = _requireTrimmedName(name);
    final id = _uuid.v4();
    final now = _clock.now().millisecondsSinceEpoch;
    return _db.transaction(() async {
      final parent = await _getNodeRow(parentId);
      if (parent == null || parent.deletedAt != null) {
        throw EntityNotFoundException('Node', parentId);
      }
      await _db
          .into(_db.nodes)
          .insert(
            NodesCompanion.insert(
              id: id,
              parentId: Value(parent.id),
              name: trimmedName,
              nodeType: NodeType.container.storageValue,
              templateType: templateType.storageValue,
              materialPath: '${parent.materialPath}$id/',
              sortOrder: Value(sortOrder),
              updatedAt: now,
            ),
          );
      return _requireNodeRow(id);
    });
  }

  @override
  Future<Node?> getNode(String id) async {
    final node = await _getNodeRow(id);
    if (node == null || node.deletedAt != null) {
      return null;
    }
    return node;
  }

  @override
  Future<List<Node>> listActiveChildren(String? parentId) {
    return _activeChildrenQuery(parentId).get();
  }

  @override
  Stream<List<Node>> watchSpaces() => watchActiveChildren(null);

  @override
  Stream<List<Node>> watchActiveChildren(String? parentId) {
    return _activeChildrenQuery(parentId).watch();
  }

  @override
  Stream<Node?> watchNode(String id) {
    final query = _db.select(_db.nodes)..where((tbl) => tbl.id.equals(id));
    return query.watchSingleOrNull().map(
      (Node? node) => (node == null || node.deletedAt != null) ? null : node,
    );
  }

  /// Active children of [parentId] (null = root) ordered by `sort_order,
  /// name`; shared by [listActiveChildren] and [watchActiveChildren] so both
  /// always agree on ordering.
  SimpleSelectStatement<$NodesTable, Node> _activeChildrenQuery(
    String? parentId,
  ) {
    return _db.select(_db.nodes)
      ..where((tbl) => tbl.deletedAt.isNull())
      ..where(
        (tbl) => parentId == null
            ? tbl.parentId.isNull()
            : tbl.parentId.equals(parentId),
      )
      ..orderBy([
        (tbl) => OrderingTerm.asc(tbl.sortOrder),
        (tbl) => OrderingTerm.asc(tbl.name),
      ]);
  }

  @override
  Future<void> moveNode(String nodeId, String? newParentId) async {
    await _db.transaction(() async {
      // 1) The node must exist and be active.
      final node = await _getNodeRow(nodeId);
      if (node == null || node.deletedAt != null) {
        throw EntityNotFoundException('Node', nodeId);
      }
      // 2) Spaces can only live at the root level. This also covers moving a
      //    space into another space or into a container.
      if (node.nodeType == NodeType.space.storageValue && newParentId != null) {
        throw InvalidMoveException('空間只能位於根層，不可移入其他節點之下');
      }
      // 3) Moving a node into itself.
      if (nodeId == newParentId) {
        throw InvalidMoveException('節點不可移入自己');
      }
      final String newPrefix;
      if (newParentId == null) {
        // 4a) Containers may be moved to the root level.
        newPrefix = '/$nodeId/';
      } else {
        // 4b) The new parent must exist and be active, and must not be the
        //     node itself or one of its descendants.
        final newParent = await _getNodeRow(newParentId);
        if (newParent == null || newParent.deletedAt != null) {
          throw EntityNotFoundException('Node', newParentId);
        }
        if (newParent.materialPath.split('/').contains(nodeId)) {
          throw InvalidMoveException('節點不可移入自己或其子孫');
        }
        newPrefix = '${newParent.materialPath}$nodeId/';
      }
      // 5) Moving below the current parent is a no-op: no write, no
      //    updated_at bump.
      if (node.parentId == newParentId) {
        return;
      }

      // 6) One statement rewrites the subtree: the moved node gets the new
      //    parent, every node under the old prefix gets the new prefix.
      final oldPrefix = node.materialPath;
      final now = _clock.now().millisecondsSinceEpoch;
      await _db.customUpdate(
        'UPDATE nodes '
        'SET parent_id = CASE WHEN id = ? THEN ? ELSE parent_id END, '
        '    material_path = ? || substr(material_path, length(?) + 1), '
        '    updated_at = ? '
        'WHERE substr(material_path, 1, length(?)) = ?',
        variables: [
          Variable.withString(nodeId),
          Variable<String>(newParentId),
          Variable.withString(newPrefix),
          Variable.withString(oldPrefix),
          Variable.withInt(now),
          Variable.withString(oldPrefix),
          Variable.withString(oldPrefix),
        ],
        updates: {_db.nodes},
      );
      // 7) Location breadcrumbs of the subtree's items changed.
      await syncSubtreeFts(_db, nodeId);
    });
  }

  @override
  Future<void> renameNode(String nodeId, String name) async {
    final trimmedName = _requireTrimmedName(name);
    await _db.transaction(() async {
      final node = await _getNodeRow(nodeId);
      if (node == null || node.deletedAt != null) {
        throw EntityNotFoundException('Node', nodeId);
      }
      final now = _clock.now().millisecondsSinceEpoch;
      await (_db.update(
        _db.nodes,
      )..where((tbl) => tbl.id.equals(nodeId))).write(
        NodesCompanion(name: Value(trimmedName), updatedAt: Value(now)),
      );
      // The breadcrumb contains this node's name, so the whole subtree's FTS
      // rows must be recomputed (TC-FTS-01).
      await syncSubtreeFts(_db, nodeId);
    });
  }

  /// Validates and trims a node name; whitespace-only names are rejected.
  String _requireTrimmedName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(name, 'name', '節點名稱不得為空白');
    }
    return trimmed;
  }

  /// Loads any node row (including soft-deleted ones) or null.
  Future<Node?> _getNodeRow(String id) {
    return (_db.select(
      _db.nodes,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
  }

  Future<Node> _requireNodeRow(String id) async {
    final node = await _getNodeRow(id);
    if (node == null) {
      throw EntityNotFoundException('Node', id);
    }
    return node;
  }
}

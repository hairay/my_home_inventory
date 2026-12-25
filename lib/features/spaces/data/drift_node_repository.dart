import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/utils/clock.dart';
import 'package:my_home_inventory/features/spaces/domain/space_template_data.dart';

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
  Future<Node> createSpace(
    String name,
    TemplateType templateType, {
    String? iconName,
    String? colorHex,
  }) async {
    final trimmedName = _requireTrimmedName(name);
    _validateColorHex(colorHex);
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
              iconName: Value(iconName),
              colorHex: Value(colorHex),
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
    String? iconName,
    String? colorHex,
  }) async {
    final trimmedName = _requireTrimmedName(name);
    _validateColorHex(colorHex);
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
              iconName: Value(iconName),
              colorHex: Value(colorHex),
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

  @override
  Stream<int> watchSubtreeItemCount(String nodeId) {
    // The prefix is looked up in a correlated subquery so the stream keeps
    // working when the subtree is renamed or moved (the material_path in the
    // nodes table is the single source of truth). A missing (or NULL) path
    // makes the comparison NULL and the count 0. The join additionally
    // requires the owning node to be active.
    return _db
        .customSelect(
          'SELECT COUNT(*) AS cnt FROM items i '
          'JOIN nodes n ON n.id = i.node_id '
          'WHERE i.deleted_at IS NULL '
          'AND n.deleted_at IS NULL '
          'AND substr(n.material_path, 1, '
          '  length((SELECT material_path FROM nodes WHERE id = ?))) = '
          '  (SELECT material_path FROM nodes WHERE id = ?)',
          variables: [Variable.withString(nodeId), Variable.withString(nodeId)],
          readsFrom: {_db.items, _db.nodes},
        )
        .watchSingle()
        .map((QueryRow row) => row.read<int>('cnt'));
  }

  @override
  Future<List<Node>> listMoveTargets(String nodeId) async {
    // 空字串 = 不排除任何子樹（物品搬移：全部作用中節點皆為候選），
    // 此時不做存在性檢查；非空 id 維持原有契約。
    final String prefix;
    if (nodeId.isEmpty) {
      prefix = '';
    } else {
      final node = await _getNodeRow(nodeId);
      if (node == null || node.deletedAt != null) {
        throw EntityNotFoundException('Node', nodeId);
      }
      prefix = node.materialPath;
    }
    final root = _db.alias(_db.nodes, 'root');
    // Root id of a node: the first path segment, i.e. the text between the
    // leading '/' and the next '/' (`/<root>/<…>/`). Table names only — no
    // user-controlled text is interpolated.
    final rootIdExpr = CustomExpression<String>(
      "substr(nodes.material_path, 2, "
      "instr(substr(nodes.material_path, 2), '/') - 1)",
    );
    // Prefix match via substr + bound variables (never LIKE) so '_' and '%'
    // inside ids stay plain text; `not()` excludes the node itself and its
    // descendants.
    final subtreePrefixExpr = FunctionCallExpression<String>('substr', [
      _db.nodes.materialPath,
      const Constant(1),
      FunctionCallExpression<int>('length', [Variable.withString(prefix)]),
    ]);

    final joined =
        _db.select(_db.nodes).join([
            innerJoin(root, root.id.equalsExp(rootIdExpr)),
          ])
          ..where(_db.nodes.deletedAt.isNull())
          ..where(root.deletedAt.isNull())
          ..orderBy(<OrderingTerm>[
            OrderingTerm.asc(root.sortOrder),
            OrderingTerm.asc(root.name),
            OrderingTerm.asc(_db.nodes.materialPath),
          ]);
    // prefix 為空（物品搬移）時 substr(path,1,0) 恆為空字串，`not()` 會
    // 排除所有列——空 id 一律不加排除條件。
    if (prefix.isNotEmpty) {
      joined.where(subtreePrefixExpr.equals(prefix).not());
    }
    final rows = await joined.get();
    return rows.map((TypedResult row) => row.readTable(_db.nodes)).toList();
  }

  @override
  Future<String> getBreadcrumb(String nodeId) => nodeBreadcrumb(_db, nodeId);

  @override
  Future<List<Node>> getAncestors(String nodeId) async {
    final Node? node = await _getNodeRow(nodeId);
    if (node == null || node.deletedAt != null) {
      return const <Node>[];
    }
    // material_path = '/<id1>/<id2>/…/<nodeId>/'；分段取回各層 id（根在前）。
    final List<String> ids = node.materialPath
        .split('/')
        .where((String segment) => segment.isNotEmpty)
        .toList();
    if (ids.isEmpty || ids.last != nodeId) {
      return const <Node>[];
    }
    final List<Node> chain = <Node>[];
    for (final String id in ids) {
      final Node? ancestor = await _getNodeRow(id);
      if (ancestor == null || ancestor.deletedAt != null) {
        return const <Node>[];
      }
      chain.add(ancestor);
    }
    // 鏈必須完整連續：第一層是根（parent 為 null），之後每層的 parent
    // 就是上一層；斷裂時與 getBreadcrumb 一樣回傳空清單。
    if (chain.first.parentId != null) {
      return const <Node>[];
    }
    for (int i = 1; i < chain.length; i++) {
      if (chain[i].parentId != chain[i - 1].id) {
        return const <Node>[];
      }
    }
    return chain;
  }

  @override
  Future<int> moveItemsAway({
    required String fromNodeId,
    required String toNodeId,
  }) {
    return _db.transaction(() async {
      final from = await _getNodeRow(fromNodeId);
      if (from == null || from.deletedAt != null) {
        throw EntityNotFoundException('Node', fromNodeId);
      }
      final to = await _getNodeRow(toNodeId);
      if (to == null || to.deletedAt != null) {
        throw EntityNotFoundException('Node', toNodeId);
      }
      // The target must not be inside the subtree that is about to be
      // deleted; equality (target == source) is covered by the same check.
      if (to.materialPath.startsWith(from.materialPath)) {
        throw InvalidMoveException('不可搬入即將刪除的容器（目標不可位於來源子樹內）');
      }

      // Active items inside the source subtree (the owning node must be
      // active as well), with their current node.
      final itemRows = await _db
          .customSelect(
            'SELECT i.id AS item_id, i.node_id AS original_node_id '
            'FROM items i '
            'JOIN nodes n ON n.id = i.node_id '
            'WHERE i.deleted_at IS NULL '
            'AND n.deleted_at IS NULL '
            'AND substr(n.material_path, 1, length(?)) = ?',
            variables: [
              Variable.withString(from.materialPath),
              Variable.withString(from.materialPath),
            ],
            readsFrom: {_db.items, _db.nodes},
          )
          .get();
      if (itemRows.isEmpty) {
        return 0;
      }

      final now = _clock.now().millisecondsSinceEpoch;
      for (final QueryRow row in itemRows) {
        final String itemId = row.read<String>('item_id');
        final String originalNodeId = row.read<String>('original_node_id');
        await (_db.update(_db.items)..where((tbl) => tbl.id.equals(itemId)))
            .write(ItemsCompanion(nodeId: Value(to.id), updatedAt: Value(now)));
        await _db
            .into(_db.inventoryLogs)
            .insert(
              InventoryLogsCompanion.insert(
                id: _uuid.v4(),
                itemId: itemId,
                actionType: InventoryActionType.move.storageValue,
                createdAt: now,
                fromNodeId: Value(originalNodeId),
                toNodeId: Value(to.id),
              ),
            );
        // The location breadcrumb changed for every moved item.
        await syncItemFts(_db, itemId);
      }
      return itemRows.length;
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

  /// Write-boundary validation for `nodes.color_hex`: when provided, the
  /// value must be `#RRGGBB` (the presentation layer falls back to the
  /// template color for legacy rows, so bad values must never be written).
  void _validateColorHex(String? colorHex) {
    if (colorHex != null && !isValidColorHex(colorHex)) {
      throw ArgumentError.value(colorHex, 'colorHex', '顏色格式應為 #RRGGBB');
    }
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

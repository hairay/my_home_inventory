import 'package:drift/drift.dart';

import '../app_database.dart';
import '../schema_sql.dart';

/// FTS index maintenance helpers (DATABASE_DESIGN.md §3).
///
/// Every helper is designed to run **inside the caller's transaction**:
/// `db.transaction(() async { ...; await syncSubtreeFts(db, id); })`. Drift
/// routes queries issued in the transaction zone to the same SQLite
/// transaction, so passing the [AppDatabase] itself is sufficient.
///
/// All user-controlled values are bound via [Variable]; table names are the
/// only string literals in the SQL snippets.
const String _breadcrumbSeparator = ' / ';

/// Wipes and fully rebuilds the `items_fts` index from the verified SQL in
/// [SchemaSql.rebuildItemsFts] (DELETE + recursive INSERT…SELECT).
///
/// The caller decides the transaction scope; for large indexes running this
/// inside one transaction is recommended.
Future<void> rebuildItemsFts(AppDatabase db) async {
  for (final statement in splitSqlStatements(SchemaSql.rebuildItemsFts)) {
    await db.customUpdate(statement, updates: {db.itemsFts});
  }
}

/// Synchronises the FTS row of a single item.
///
/// Convenience shorthand for `syncItemsFts(db, [itemId])`.
Future<void> syncItemFts(AppDatabase db, String itemId) {
  return syncItemsFts(db, [itemId]);
}

/// Deletes and — for items still active — rebuilds the FTS rows of exactly
/// [itemIds], no matter which node they live under. Used by batch restore and
/// by single-item mutations.
Future<void> syncItemsFts(AppDatabase db, Iterable<String> itemIds) async {
  final uniqueIds = itemIds.toSet();
  if (uniqueIds.isEmpty) {
    return;
  }
  for (final itemId in uniqueIds) {
    await _deleteFtsRow(db, itemId);

    final rows = await db
        .customSelect(
          'SELECT node_id, name, COALESCE(notes, \'\') AS notes '
          'FROM items WHERE id = ? AND deleted_at IS NULL',
          variables: [Variable.withString(itemId)],
          readsFrom: {db.items},
        )
        .get();
    if (rows.isEmpty) {
      continue;
    }
    final row = rows.single;
    final nodeId = row.read<String>('node_id');
    final tagNames = await _tagNamesFor(db, itemId);
    final locationPath = await nodeBreadcrumb(db, nodeId);

    await db.customUpdate(
      'INSERT INTO items_fts (item_id, name, notes, tag_names, location_path) '
      'VALUES (?, ?, ?, ?, ?)',
      variables: [
        Variable.withString(itemId),
        Variable.withString(row.read<String>('name')),
        Variable.withString(row.read<String>('notes')),
        Variable.withString(tagNames),
        Variable.withString(locationPath),
      ],
      updates: {db.itemsFts},
    );
  }
}

/// Synchronises the FTS rows of every item living inside the subtree of
/// [nodeId] (based on the node's **current** `material_path` prefix).
///
/// Items outside the subtree are never touched, which keeps the index of the
/// rest of the library intact. Same fields as the full rebuild are recomputed
/// (name, notes, tag names and the location breadcrumb), so container renames
/// and moves reflect in search immediately (DATABASE_DESIGN.md §3.3).
Future<void> syncSubtreeFts(AppDatabase db, String nodeId) async {
  final rows = await db
      .customSelect(
        'SELECT material_path FROM nodes WHERE id = ?',
        variables: [Variable.withString(nodeId)],
        readsFrom: {db.nodes},
      )
      .get();
  if (rows.isEmpty) {
    return;
  }
  final prefix = rows.single.read<String>('material_path');

  final affected = await db
      .customSelect(
        'SELECT i.id AS item_id FROM items i '
        'JOIN nodes n ON n.id = i.node_id '
        // substr prefix match (not LIKE) so '_' and '%' are plain text.
        'WHERE substr(n.material_path, 1, length(?)) = ?',
        variables: [Variable.withString(prefix), Variable.withString(prefix)],
        readsFrom: {db.items, db.nodes},
      )
      .get();
  await syncItemsFts(db, affected.map((row) => row.read<String>('item_id')));
}

/// Builds the location breadcrumb (root first) for [nodeId], e.g.
/// `書房 / 書櫃 / 相簿`. Mirrors the recursive CTE of the full rebuild,
/// including two of its rules:
///
/// * soft-deleted ancestors terminate the chain, and
/// * a chain that does **not** reach a root node (its topmost node still has
///   a parent) yields an empty string, exactly like the rebuild's
///   `COALESCE((SELECT full_path ...), '')` would — an item whose ancestor
///   chain is broken has no location path in a rebuilt index either.
Future<String> nodeBreadcrumb(AppDatabase db, String nodeId) async {
  final rows = await db
      .customSelect(
        'WITH RECURSIVE chain(id, name, parent_id, depth) AS ('
        '  SELECT id, name, parent_id, 0 FROM nodes '
        '  WHERE id = ? AND deleted_at IS NULL '
        '  UNION ALL '
        '  SELECT n.id, n.name, n.parent_id, c.depth + 1 '
        '  FROM nodes n JOIN chain c ON n.id = c.parent_id '
        '  WHERE n.deleted_at IS NULL '
        ') '
        'SELECT parent_id, name FROM chain ORDER BY depth',
        variables: [Variable.withString(nodeId)],
        readsFrom: {db.nodes},
      )
      .get();
  if (rows.isEmpty) {
    return '';
  }
  // depth 0 is the item's own node, so the last row is the topmost ancestor
  // reached; the chain is complete only when its parent_id is NULL (root).
  final topmostParentId = rows.last.readNullable<String>('parent_id');
  if (topmostParentId != null) {
    return '';
  }
  // The breadcrumb reads root-first.
  final names = rows.map((row) => row.read<String>('name')).toList();
  return names.reversed.join(_breadcrumbSeparator);
}

Future<void> _deleteFtsRow(AppDatabase db, String itemId) {
  return db.customUpdate(
    'DELETE FROM items_fts WHERE item_id = ?',
    variables: [Variable.withString(itemId)],
    updates: {db.itemsFts},
  );
}

/// Active tag names of [itemId], space-separated like the rebuild SQL's
/// `GROUP_CONCAT(t.name, ' ')`.
Future<String> _tagNamesFor(AppDatabase db, String itemId) async {
  final row = await db
      .customSelect(
        'SELECT GROUP_CONCAT(t.name, \' \') AS tag_names '
        'FROM item_tags it '
        'JOIN tags t ON t.id = it.tag_id AND t.deleted_at IS NULL '
        'WHERE it.item_id = ? AND it.deleted_at IS NULL',
        variables: [Variable.withString(itemId)],
        readsFrom: {db.itemTags, db.tags},
      )
      .getSingle();
  return row.readNullable<String>('tag_names') ?? '';
}

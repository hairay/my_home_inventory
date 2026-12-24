import 'package:drift/drift.dart';

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart' as fts;
import 'package:my_home_inventory/core/database/fts/search_query_router.dart';

import '../domain/search_hit.dart';
import '../domain/search_repository.dart';

/// Drift-backed [SearchRepository] implementing the SQL routing rules of
/// DATABASE_DESIGN.md §3.2.
class DriftSearchRepository implements SearchRepository {
  DriftSearchRepository(this._db);

  final AppDatabase _db;

  /// Result cap shared by both routes (core/constants.dart).
  static const int _limit = kSearchResultLimit;

  @override
  Future<List<SearchHit>> search(String rawQuery) async {
    final route = routeFor(rawQuery);
    switch (route) {
      case SearchRoute.none:
        return const [];
      case SearchRoute.ftsTrigram:
        return _searchWithFts(escapeFtsPhrase(rawQuery.trim()));
      case SearchRoute.like:
        return _searchWithLike(escapeLikePattern(rawQuery.trim()));
    }
  }

  @override
  Future<void> rebuildItemsFts() {
    return _db.transaction(() => fts.rebuildItemsFts(_db));
  }

  /// Full-text route: FTS5 `trigram` MATCH with a literal escaped phrase,
  /// ranked by `bm25` ascending (best match first).
  Future<List<SearchHit>> _searchWithFts(String escapedPhrase) async {
    final rows = await _db
        .customSelect(
          'SELECT i.id AS item_id, i.name AS item_name, '
          '       i.node_id AS node_id, '
          '       items_fts.location_path AS location_path '
          'FROM items_fts '
          'JOIN items i ON i.id = items_fts.item_id '
          'WHERE items_fts MATCH ? AND i.deleted_at IS NULL '
          'ORDER BY bm25(items_fts) '
          'LIMIT $_limit',
          variables: [Variable.withString(escapedPhrase)],
          readsFrom: {_db.itemsFts, _db.items},
        )
        .get();
    return [
      for (final row in rows)
        SearchHit(
          itemId: row.read<String>('item_id'),
          name: row.read<String>('item_name'),
          nodeId: row.read<String>('node_id'),
          locationPath: row.read<String>('location_path'),
        ),
    ];
  }

  /// LIKE fallback route for 1–2 character queries. Matches item name, notes,
  /// tag names and the node's name; only items below active nodes are
  /// returned. The breadcrumb is fetched per hit with a second query.
  Future<List<SearchHit>> _searchWithLike(String escapedQuery) async {
    final pattern = '%$escapedQuery%';
    final rows = await _db
        .customSelect(
          'SELECT DISTINCT i.id AS item_id, i.name AS item_name, '
          '       i.node_id AS node_id '
          'FROM items i '
          'LEFT JOIN item_tags it ON it.item_id = i.id AND it.deleted_at IS NULL '
          'LEFT JOIN tags t ON t.id = it.tag_id AND t.deleted_at IS NULL '
          'JOIN nodes n ON n.id = i.node_id AND n.deleted_at IS NULL '
          'WHERE i.deleted_at IS NULL AND ('
          "  i.name LIKE ? ESCAPE '\\' "
          "  OR COALESCE(i.notes, '') LIKE ? ESCAPE '\\' "
          "  OR COALESCE(t.name, '') LIKE ? ESCAPE '\\' "
          "  OR n.name LIKE ? ESCAPE '\\'"
          ') '
          // The spec defines no order; sort deterministically for stable
          // results in UI and tests.
          'ORDER BY i.name, i.id '
          'LIMIT $_limit',
          variables: [
            Variable.withString(pattern),
            Variable.withString(pattern),
            Variable.withString(pattern),
            Variable.withString(pattern),
          ],
          readsFrom: {_db.items, _db.itemTags, _db.tags, _db.nodes},
        )
        .get();
    final hits = <SearchHit>[];
    for (final row in rows) {
      final nodeId = row.read<String>('node_id');
      hits.add(
        SearchHit(
          itemId: row.read<String>('item_id'),
          name: row.read<String>('item_name'),
          nodeId: nodeId,
          locationPath: await fts.nodeBreadcrumb(_db, nodeId),
        ),
      );
    }
    return hits;
  }
}

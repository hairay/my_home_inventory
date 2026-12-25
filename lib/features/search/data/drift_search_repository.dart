import 'package:drift/drift.dart';

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart' as fts;
import 'package:my_home_inventory/core/database/fts/search_query_router.dart';
import 'package:my_home_inventory/core/utils/calendar_date.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';

import '../domain/item_filter.dart';
import '../domain/search_hit.dart';
import '../domain/search_repository.dart';

/// Drift-backed [SearchRepository] implementing the SQL routing rules of
/// DATABASE_DESIGN.md §3.2（兩條路由與篩選共用同一條查詢管線，P2-5；
/// 篩選查詢另提供即時串流，P2-5 審查 C）。
class DriftSearchRepository implements SearchRepository {
  DriftSearchRepository(this._db);

  final AppDatabase _db;

  /// Result cap shared by both routes (core/constants.dart).
  static const int _limit = kSearchResultLimit;

  @override
  Future<List<SearchHit>> search(String rawQuery) {
    // 既有契約不變：空（或純空白）查詢不搜尋。其餘行為與
    // searchWithFilter（無篩選條件）一致。
    if (routeFor(rawQuery) == SearchRoute.none) {
      return Future<List<SearchHit>>.value(const <SearchHit>[]);
    }
    return _searchOnce(rawQuery, const ItemFilter(), todayIso: null);
  }

  @override
  Future<List<SearchHit>> searchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  }) {
    // 到期篩選需要「今天」的 ISO 日期：取注入時鐘回傳時間的日曆日
    // （本地時區年月日，見 `calendarDate`），與 todayProvider 同一處理。
    final String? todayIso = filter.expiry == ExpiryFilter.any
        ? null
        : formatIsoDate(calendarDate(now));
    return _searchOnce(rawQuery, filter, todayIso: todayIso);
  }

  @override
  Stream<List<SearchHit>> watchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  }) async* {
    final String? todayIso = filter.expiry == ExpiryFilter.any
        ? null
        : formatIsoDate(calendarDate(now));
    yield* _watchSearch(rawQuery, filter, todayIso: todayIso);
  }

  @override
  Future<void> rebuildItemsFts() {
    return _db.transaction(() => fts.rebuildItemsFts(_db));
  }

  /// 一次性查詢（`search`／`searchWithFilter` 的同步語意）。
  Future<List<SearchHit>> _searchOnce(
    String rawQuery,
    ItemFilter filter, {
    required String? todayIso,
  }) async {
    // 位置篩選需要節點的 material_path 前綴；指定的節點不存在或已軟刪除
    // 代表其子樹不存在，結果必為空。
    final String? prefix = await _activeMaterialPath(filter.locationNodeId);
    if (filter.locationNodeId != null && prefix == null) {
      return const <SearchHit>[];
    }
    final _SearchQuery query = _buildSearchQuery(
      rawQuery,
      filter,
      todayIso: todayIso,
      locationPrefix: prefix,
    );
    final rows = await _db
        .customSelect(
          query.sql,
          variables: query.variables,
          readsFrom: query.readsFrom,
        )
        .get();
    return _rowsToHits(rows);
  }

  /// 即時串流（`watchWithFilter`）：items／nodes／item_lots／items_fts／
  /// tags／item_tags 任一變動時，drift 重新執行查詢並發出新結果。
  Stream<List<SearchHit>> _watchSearch(
    String rawQuery,
    ItemFilter filter, {
    required String? todayIso,
  }) async* {
    final String? prefix = await _activeMaterialPath(filter.locationNodeId);
    if (filter.locationNodeId != null && prefix == null) {
      yield const <SearchHit>[];
      return;
    }
    final _SearchQuery query = _buildSearchQuery(
      rawQuery,
      filter,
      todayIso: todayIso,
      locationPrefix: prefix,
    );
    yield* _db
        .customSelect(
          query.sql,
          variables: query.variables,
          readsFrom: query.readsFrom,
        )
        .watch()
        .map(_rowsToHits);
  }

  /// 組出單一查詢：`search_base` CTE 依查詢路由產生候選（FTS `bm25` 排序
  /// 值／§3.2 的 LIKE 四欄位查詢／全部作用中物品，皆附 location_path），
  /// 外層 JOIN `items`、`nodes`（皆限作用中）與作用中批次聚合子查詢
  /// （總量、有庫存批次的最早到期日），套用篩選條件後排序取前 [_limit]
  /// 筆。
  ///
  /// FTS 路由的基底（別名 `d`）：只在 **MATCH 命中列** 中以
  /// `GROUP BY item_id` 取 `MIN(bm25)` 去重——每個 item_id 恰一列、排名為
  /// 其最佳命中。`items_fts` 即使因歷史因素殘留同一 item_id 的重複列，
  /// 候選也不重複；且去重不看未命中的列，最小 rowid 的殘留列若不匹配
  /// 查詢，物品仍可被搜尋（不會被隱藏）。
  ///
  /// FTS5 輔助函式（bm25）不得直接出現於 aggregate 查詢（SQLite 限制：
  /// `unable to use function bm25 in the requested context`）。bm25 置於
  /// 最內層子查詢，其 `LIMIT -1`（即不設上限）阻止查詢扁平化把它併入外層
  /// 的 GROUP BY（EXPLAIN QUERY PLAN 中子查詢為獨立的 CO-ROUTINE），故
  /// 中間層的聚合合法。
  ///
  /// `location_path` 為該聚合查詢的 bare column：SQLite 對「查詢中恰有
  /// 一個 min()／max()」的聚合保證 bare column 取值自帶有該最小值的輸入
  /// 列，故位置麵包屑來自最佳排名的命中列；外層因此不再 join
  /// `items_fts`，location 麵包屑改由各路由的 base 直接輸出。
  ///
  /// 所有值一律以 [Variable] 繫結；SQL 內僅內插固定的表名／欄名片段與
  /// 依集合大小產生的 `?` 佔位符（tagIds 的 IN 清單）。
  _SearchQuery _buildSearchQuery(
    String rawQuery,
    ItemFilter filter, {
    required String? todayIso,
    required String? locationPrefix,
  }) {
    final List<Variable<Object>> variables = <Variable<Object>>[];
    final List<String> conditions = <String>[];

    final SearchRoute route = routeFor(rawQuery);
    String baseSql;
    String orderSql;
    if (route == SearchRoute.ftsTrigram) {
      variables.add(Variable<Object>(escapeFtsPhrase(rawQuery.trim())));
      baseSql =
          'SELECT d.item_id AS item_id, d.rank AS rank, '
          'd.location_path AS location_path '
          'FROM ('
          'SELECT item_id, MIN(r) AS rank, location_path FROM ('
          'SELECT item_id, bm25(items_fts) AS r, location_path '
          'FROM items_fts '
          'WHERE items_fts MATCH ? '
          'LIMIT -1'
          ') GROUP BY item_id'
          ') d';
      orderSql = 'b.rank, i.name, i.id';
    } else if (route == SearchRoute.like) {
      final String pattern = '%${escapeLikePattern(rawQuery.trim())}%';
      for (var i = 0; i < 4; i++) {
        variables.add(Variable<Object>(pattern));
      }
      baseSql =
          'SELECT DISTINCT i.id AS item_id, NULL AS rank, '
          'f.location_path AS location_path '
          'FROM items i '
          'LEFT JOIN item_tags it ON it.item_id = i.id AND it.deleted_at IS NULL '
          'LEFT JOIN tags t ON t.id = it.tag_id AND t.deleted_at IS NULL '
          'JOIN nodes n ON n.id = i.node_id AND n.deleted_at IS NULL '
          'LEFT JOIN items_fts f ON f.item_id = i.id '
          'WHERE i.deleted_at IS NULL AND ('
          "  i.name LIKE ? ESCAPE '\\' "
          "  OR COALESCE(i.notes, '') LIKE ? ESCAPE '\\' "
          "  OR COALESCE(t.name, '') LIKE ? ESCAPE '\\' "
          "  OR n.name LIKE ? ESCAPE '\\'"
          ')';
      orderSql = 'i.name, i.id';
    } else {
      // 無查詢（純篩選）：以全部作用中物品為基底。
      baseSql =
          'SELECT i.id AS item_id, NULL AS rank, '
          'f.location_path AS location_path '
          'FROM items i '
          'LEFT JOIN items_fts f ON f.item_id = i.id '
          'WHERE i.deleted_at IS NULL';
      orderSql = 'i.name, i.id';
    }

    // 位置：material_path 前綴比對（substr，與 FTS 同步的子樹規則一致；
    // 不用 LIKE，使 `_`、`%` 為純文字）。
    if (locationPrefix != null) {
      conditions.add('substr(n.material_path, 1, length(?)) = ?');
      variables
        ..add(Variable<Object>(locationPrefix))
        ..add(Variable<Object>(locationPrefix));
    }

    // 到期狀態：以作用中批次的最早到期日（聚合欄 earliest_expiry）判定；
    // 日期以 'YYYY-MM-DD' 文字比較（ISO 格式字典序即日曆序），NULL
    //（無到期日）在任何比較下皆不成立，自動被排除。
    if (filter.expiry == ExpiryFilter.expired) {
      conditions.add('a.earliest_expiry < ?');
      variables.add(Variable<Object>(todayIso!));
    } else if (filter.expiry == ExpiryFilter.expiringSoon) {
      // SQLite 日期運算：快到期 = 今天 ≤ 最早到期日 ≤
      // date(今天, '+' || 提醒天數 || ' days')；提醒天數以物品自訂
      // remind_days_before 優先，未設定用預設值。
      conditions.add(
        "(a.earliest_expiry >= ? AND a.earliest_expiry <= "
        "date(?, '+' || COALESCE(i.remind_days_before, ?) || ' days'))",
      );
      variables
        ..add(Variable<Object>(todayIso!))
        ..add(Variable<Object>(todayIso))
        ..add(Variable<Object>(kDefaultRemindDaysBefore));
    }

    // 低庫存：門檻已設定且作用中批次總量（無批次為 0）≤ 門檻。
    if (filter.lowStockOnly) {
      conditions.add(
        'i.min_quantity IS NOT NULL '
        'AND CAST(COALESCE(a.total_qty, 0) AS REAL) <= i.min_quantity',
      );
    }

    // 標籤 any-of：作用中的 item_tags 連結命中任一勾選標籤（標籤本身
    // 亦須作用中）即符合。
    if (filter.tagIds.isNotEmpty) {
      final String placeholders = List<String>.filled(
        filter.tagIds.length,
        '?',
      ).join(', ');
      conditions.add(
        'EXISTS (SELECT 1 FROM item_tags it2 '
        'JOIN tags t3 ON t3.id = it2.tag_id AND t3.deleted_at IS NULL '
        'WHERE it2.item_id = i.id AND it2.deleted_at IS NULL '
        'AND it2.tag_id IN ($placeholders))',
      );
      for (final String tagId in filter.tagIds) {
        variables.add(Variable<Object>(tagId));
      }
    }

    final StringBuffer sql = StringBuffer()
      ..write('WITH search_base AS (')
      ..write(baseSql)
      ..write(') ')
      ..write(
        'SELECT i.id AS item_id, i.name AS item_name, '
        'i.node_id AS node_id, '
        'i.remind_days_before AS remind_days_before, '
        "COALESCE(b.location_path, '') AS location_path, "
        'CAST(COALESCE(a.total_qty, 0) AS REAL) AS total_qty, '
        'a.earliest_expiry AS earliest_expiry '
        'FROM search_base b '
        'JOIN items i ON i.id = b.item_id AND i.deleted_at IS NULL '
        'JOIN nodes n ON n.id = i.node_id AND n.deleted_at IS NULL '
        'LEFT JOIN ('
        'SELECT item_id, SUM(quantity) AS total_qty, '
        'MIN(CASE WHEN quantity > 0 THEN expiry_date END) AS earliest_expiry '
        'FROM item_lots WHERE deleted_at IS NULL '
        'GROUP BY item_id'
        ') a ON a.item_id = i.id',
      );
    if (conditions.isNotEmpty) {
      sql
        ..write(' WHERE ')
        ..write(conditions.join(' AND '));
    }
    sql
      ..write(' ORDER BY ')
      ..write(orderSql)
      ..write(' LIMIT $_limit');

    return _SearchQuery(
      sql: sql.toString(),
      variables: variables,
      readsFrom: <ResultSetImplementation<Object, Object>>{
        _db.items,
        _db.nodes,
        _db.itemLots,
        _db.itemsFts,
        _db.itemTags,
        _db.tags,
      },
    );
  }

  /// 把查詢列轉為 [SearchHit]，並做 **keep-first 去重**（依 `hit.itemId`，
  /// 同一物品只保留第一列）：FTS／LIKE／無查詢三路由在此一處覆蓋——
  ///
  /// * FTS 路由：基底查詢已 `GROUP BY item_id` 去重，此處為保險。
  /// * LIKE／無查詢路由：`LEFT JOIN items_fts` 於索引殘留同一 `item_id`
  ///   的重複列（歷史資料、同步中斷）時會產生重複列（LIKE 的 DISTINCT
  ///   無法涵蓋 location_path 不同的殘留列；無查詢路由無 DISTINCT），
  ///   keep-first 依輸入順序只留第一列，三路由皆不重複。
  List<SearchHit> _rowsToHits(List<QueryRow> rows) {
    final List<SearchHit> hits = <SearchHit>[];
    final Set<String> seenItemIds = <String>{};
    for (final QueryRow row in rows) {
      final String itemId = row.read<String>('item_id');
      if (!seenItemIds.add(itemId)) {
        continue;
      }
      hits.add(
        SearchHit(
          itemId: itemId,
          name: row.read<String>('item_name'),
          nodeId: row.read<String>('node_id'),
          remindDaysBefore: row.readNullable<int>('remind_days_before'),
          locationPath: row.read<String>('location_path'),
          totalQuantity: row.read<double>('total_qty'),
          earliestExpiry: tryParseIsoDateLenient(
            row.readNullable<String>('earliest_expiry'),
          ),
        ),
      );
    }
    return hits;
  }

  /// 位置篩選節點的 `material_path`；節點不存在或已軟刪除時為 null。
  Future<String?> _activeMaterialPath(String? nodeId) async {
    final String? requested = nodeId;
    if (requested == null) {
      return null;
    }
    final rows = await _db
        .customSelect(
          'SELECT material_path FROM nodes '
          'WHERE id = ? AND deleted_at IS NULL',
          variables: [Variable<Object>(requested)],
          readsFrom: {_db.nodes},
        )
        .get();
    if (rows.isEmpty) {
      return null;
    }
    return rows.single.read<String>('material_path');
  }
}

/// 組裝完成的查詢：SQL 文本、繫結變數與 stream 更新所需的資料表集合。
final class _SearchQuery {
  const _SearchQuery({
    required this.sql,
    required this.variables,
    required this.readsFrom,
  });

  final String sql;
  final List<Variable<Object>> variables;
  final Set<ResultSetImplementation<Object, Object>> readsFrom;
}

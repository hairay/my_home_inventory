import 'item_filter.dart';
import 'search_hit.dart';

/// Repository contract for the two-tier search (FTS5 trigram vs. LIKE) and
/// the filterable search pipeline（P2-5）.
abstract class SearchRepository {
  /// Searches items for [rawQuery] and returns at most 100 hits.
  ///
  /// Routing (DATABASE_DESIGN.md §3.2): empty → no results, >= 3 runes → FTS,
  /// 1–2 runes → LIKE fallback.
  Future<List<SearchHit>> search(String rawQuery);

  /// 搜尋並套用篩選條件（查詢與 [filter] 可任意組合；P2-5）。
  ///
  /// * 路由與 [search] 相同：≥ 3 字走 FTS5 trigram（依 `bm25` 排序）、
  ///   1–2 字走 `LIKE … ESCAPE`；空查詢時以「全部作用中物品」為基底
  ///   （空查詢＋無篩選即回傳全部作用中物品；application 層的
  ///   `searchResultsProvider` 會先擋下此情況，不觸發 DB）。
  /// * 篩選語意：位置為節點子樹（含本身）；到期狀態依有庫存批次的最早
  ///   到期日與物品自訂提醒天數（未設定用預設值）判定，無到期日者不屬
  ///   於已過期／快到期；低庫存為 `min_quantity` 非 null 且總量 ≤ 門檻；
  ///   標籤為 any-of。
  /// * [now] 為注入時鐘的當下時間（到期篩選據此判定「今天」，以
  ///   `calendarDate` 取日曆日）。
  /// * 結果上限 100 筆；FTS 路由依 `bm25` 排序，其餘依 `name, id`。
  Future<List<SearchHit>> searchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  });

  /// [searchWithFilter] 的即時串流版（P2-5 審查 C）：物品、節點、批次、
  /// 標籤或 `items_fts` 索引變動時自動發出新的查詢結果。呼叫端（如搜尋
  /// 分頁常駐）不必自行失效重查；訂閱的第一筆事件為當下的查詢結果。
  Stream<List<SearchHit>> watchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  });

  /// Wipes and rebuilds the whole `items_fts` index.
  Future<void> rebuildItemsFts();
}

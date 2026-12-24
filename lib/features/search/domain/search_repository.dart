import 'search_hit.dart';

/// Repository contract for the two-tier search (FTS5 trigram vs. LIKE).
abstract class SearchRepository {
  /// Searches items for [rawQuery] and returns at most 100 hits.
  ///
  /// Routing (DATABASE_DESIGN.md §3.2): empty → no results, >= 3 runes → FTS,
  /// 1–2 runes → LIKE fallback.
  Future<List<SearchHit>> search(String rawQuery);

  /// Wipes and rebuilds the whole `items_fts` index.
  Future<void> rebuildItemsFts();
}

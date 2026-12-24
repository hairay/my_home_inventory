import '../../constants.dart';

/// Search query routing for the two-tier search strategy
/// (DATABASE_DESIGN.md §3.2).
///
/// The FTS5 `trigram` tokenizer cannot answer 1–2 character queries, so short
/// queries are routed to a `LIKE` fallback. The threshold counts Unicode
/// runes (not UTF-16 code units), so CJK text and emoji are measured by user
/// perceived characters. The threshold itself lives in
/// `kMinTrigramQueryLength` (core/constants.dart).
enum SearchRoute {
  /// Empty (or whitespace-only) query: no search should run.
  none,

  /// Query with >= 3 runes: full-text search over `items_fts`.
  ftsTrigram,

  /// Query with 1–2 runes: `LIKE` fallback across name/notes/tags/node name.
  like,
}

/// Routes [rawQuery] to the search implementation.
///
/// The query is trimmed before counting: leading/trailing whitespace does not
/// count towards the threshold.
SearchRoute routeFor(String rawQuery) {
  final trimmed = rawQuery.trim();
  if (trimmed.isEmpty) {
    return SearchRoute.none;
  }
  return trimmed.runes.length >= kMinTrigramQueryLength
      ? SearchRoute.ftsTrigram
      : SearchRoute.like;
}

/// Escapes [query] into a literal FTS5 phrase: wrapped in double quotes with
/// inner quotes doubled, so FTS operators (`*`, `NEAR`, `AND`, …) and user
/// quotes are matched as plain text.
String escapeFtsPhrase(String query) {
  final escaped = query.replaceAll('"', '""');
  return '"$escaped"';
}

/// Escapes [query] for use inside a SQL `LIKE` pattern with `ESCAPE '\'`.
///
/// `\`, `%` and `_` are prefixed with a backslash so they lose their wildcard
/// meaning; the SQL side must declare `LIKE ... ESCAPE '\'`.
String escapeLikePattern(String query) =>
    query.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');

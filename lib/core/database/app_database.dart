import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'schema_sql.dart';
import 'tables/barcode_cache.dart';
import 'tables/identifiers.dart';
import 'tables/item_lots.dart';
import 'tables/item_tags.dart';
import 'tables/items.dart';
import 'tables/items_fts.dart';
import 'tables/inventory_logs.dart';
import 'tables/media.dart';
import 'tables/nodes.dart';
import 'tables/saved_filters.dart';
import 'tables/tags.dart';

part 'app_database.g.dart';

/// Drift database for schema v1.
///
/// All tables, indexes, the FTS5 virtual table and the soft-delete trigger are
/// created by the verified DDL in `schema_sql.dart` — deliberately **not** via
/// `m.createAll()` — because the DDL relies on SQLite-specific features
/// (partial indexes with WHERE, table-level CHECK constraints, the FTS5
/// trigram tokenizer and a trigger) that Drift table classes cannot express.
/// The table classes in `tables/` therefore only mirror the DDL for typed
/// queries, and column parity with the DDL is enforced by tests.
@DriftDatabase(
  tables: [
    Nodes,
    Items,
    ItemLots,
    InventoryLogs,
    Media,
    Identifiers,
    BarcodeCache,
    Tags,
    ItemTags,
    SavedFilters,
    ItemsFts,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// Opens the production database at [file] on a background isolate.
  ///
  /// Used by the app shell (wired to path_provider in a later phase).
  factory AppDatabase.open(File file) {
    return AppDatabase(
      LazyDatabase(() => NativeDatabase.createInBackground(file)),
    );
  }

  @override
  int get schemaVersion => 1;

  /// v1 is the first shipped schema, so there is no upgrade path yet.
  ///
  /// Every future schema change must bump [schemaVersion] and add an
  /// `onUpgrade` step together with a migration test
  /// (DATABASE_DESIGN.md §6). Destructive migration is never allowed.
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      // Drift 2.36.0 runs onCreate/onUpgrade directly in its internal
      // opening sequence without wrapping them in a transaction, so the
      // whole DDL script is executed inside one explicit transaction to
      // keep schema creation atomic.
      await transaction(() async {
        for (final statement in SchemaSql.createStatementsV1) {
          await customStatement(statement);
        }
      });
    },
    beforeOpen: (details) async {
      // PRAGMAs must run outside transactions; beforeOpen is called after
      // migrations and outside any transaction.
      for (final pragma in SchemaSql.pragmas) {
        await customStatement(pragma);
      }
    },
  );
}

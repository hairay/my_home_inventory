import 'package:drift/drift.dart';

/// Drift mirror of the FTS5 virtual table `items_fts` in `schema_sql.dart`.
///
/// The virtual table itself is created by the verified DDL
/// (`CREATE VIRTUAL TABLE ... USING fts5(..., tokenize = 'trigram')`).
/// Declaring it here only enables typed selects (`db.select(db.itemsFts)`)
/// and stream `readsFrom` bookkeeping; drift must not recreate the table.
@DataClassName('ItemFtsRow')
class ItemsFts extends Table {
  TextColumn get itemId => text()();
  TextColumn get name => text()();
  TextColumn get notes => text()();
  TextColumn get tagNames => text()();
  TextColumn get locationPath => text()();
}

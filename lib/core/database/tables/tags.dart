import 'package:drift/drift.dart';

/// Drift mirror of the `tags` DDL in `schema_sql.dart`.
///
/// Name uniqueness only applies to active rows via the partial unique index
/// `uq_tags_name_active` (WHERE deleted_at IS NULL).
class Tags extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get colorHex => text().nullable()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

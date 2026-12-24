import 'package:drift/drift.dart';

/// Drift mirror of the `barcode_cache` DDL in `schema_sql.dart`.
///
/// Offline-first personal barcode cache; the barcode itself is the primary
/// key. A user-entered entry (`source = 'USER'`) outranks external lookups.
class BarcodeCache extends Table {
  TextColumn get barcode => text()();
  TextColumn get productName => text()();
  TextColumn get brand => text().nullable()();
  TextColumn get defaultCategory => text().nullable()();
  TextColumn get source => text()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {barcode};
}

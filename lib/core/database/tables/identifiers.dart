import 'package:drift/drift.dart';

/// Drift mirror of the `identifiers` DDL in `schema_sql.dart`.
///
/// Custom QR codes and NFC tags. `target_type`/`target_id` are a polymorphic
/// reference with no DB foreign key; target existence is validated by the
/// repository layer. Product barcodes belong to `items.barcode`, not here.
class Identifiers extends Table {
  TextColumn get id => text()();
  TextColumn get targetType => text()();
  TextColumn get targetId => text()();
  TextColumn get kind => text()();
  TextColumn get codeValue => text()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

import 'package:drift/drift.dart';

/// Drift mirror of the `inventory_logs` DDL in `schema_sql.dart`.
///
/// Audit trail of every quantity and location change.
class InventoryLogs extends Table {
  TextColumn get id => text()();

  /// Polymorphic reference without a DB foreign key; existence is validated by
  /// the repository layer (AI_CODING_RULES.md §2.3).
  TextColumn get itemId => text()();
  TextColumn get lotId => text().nullable()();
  TextColumn get actionType => text()();
  RealColumn get quantityDelta => real().nullable()();
  TextColumn get fromNodeId => text().nullable()();
  TextColumn get toNodeId => text().nullable()();
  TextColumn get note => text().nullable()();
  TextColumn get actorId => text().nullable()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

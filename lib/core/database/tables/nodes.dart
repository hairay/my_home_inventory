import 'package:drift/drift.dart';

/// Drift mirror of the `nodes` DDL in `schema_sql.dart` (DATABASE_DESIGN.md §2).
///
/// Table creation is performed by [SchemaSql.createTablesV1]; this class only
/// provides typed queries and `readsFrom` targets. Every column must stay in
/// sync with the verified DDL, which is asserted by
/// `test/core/database/app_database_schema_test.dart`.
class Nodes extends Table {
  TextColumn get id => text()();

  /// NULL exactly when node_type is 'SPACE'; enforced by a DDL CHECK.
  TextColumn get parentId =>
      text().nullable().references(Nodes, #id, onDelete: KeyAction.restrict)();

  TextColumn get name => text()();
  TextColumn get nodeType => text()();
  TextColumn get templateType => text()();
  TextColumn get materialPath => text()();
  TextColumn get iconName => text().nullable()();
  TextColumn get colorHex => text().nullable()();
  TextColumn get backgroundImagePath => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();
  TextColumn get deleteBatchId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

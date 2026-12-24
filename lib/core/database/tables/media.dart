import 'package:drift/drift.dart';

import 'items.dart';

/// Drift mirror of the `media` DDL in `schema_sql.dart`.
///
/// Photos and attachments with soft delete for the 30-day purge job.
class Media extends Table {
  TextColumn get id => text()();
  TextColumn get itemId =>
      text().references(Items, #id, onDelete: KeyAction.cascade)();

  /// Relative to the app's private directory.
  TextColumn get filePath => text()();
  TextColumn get thumbPath => text().nullable()();
  TextColumn get originalPath => text().nullable()();
  TextColumn get mediaType => text()();
  IntColumn get sizeBytes => integer().withDefault(const Constant(0))();

  /// 0/1 in SQL; the CHECK constraint lives in the DDL.
  BoolColumn get isPrimary => boolean().withDefault(const Constant(false))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();
  TextColumn get deleteBatchId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

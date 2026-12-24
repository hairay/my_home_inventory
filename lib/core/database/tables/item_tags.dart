import 'package:drift/drift.dart';

import 'items.dart';
import 'tags.dart';

/// Drift mirror of the `item_tags` DDL in `schema_sql.dart`.
///
/// Many-to-many link with a composite primary key.
class ItemTags extends Table {
  TextColumn get itemId =>
      text().references(Items, #id, onDelete: KeyAction.cascade)();
  TextColumn get tagId =>
      text().references(Tags, #id, onDelete: KeyAction.cascade)();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {itemId, tagId};
}

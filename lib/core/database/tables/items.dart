import 'package:drift/drift.dart';

import 'nodes.dart';

/// Drift mirror of the `items` DDL in `schema_sql.dart` (DATABASE_DESIGN.md §2).
///
/// Describes what an item is and where it lives; quantities and expiry dates
/// live in `item_lots`.
class Items extends Table {
  TextColumn get id => text()();
  TextColumn get nodeId =>
      text().references(Nodes, #id, onDelete: KeyAction.restrict)();
  TextColumn get name => text()();
  TextColumn get barcode => text().nullable()();
  TextColumn get unit => text().nullable()();
  RealColumn get minQuantity => real().nullable()();
  IntColumn get remindDaysBefore => integer().nullable()();
  TextColumn get currency => text().withDefault(const Constant('TWD'))();
  TextColumn get warrantyDate => text().nullable()();
  TextColumn get loanedTo => text().nullable()();
  TextColumn get loanedDate => text().nullable()();
  TextColumn get notes => text().nullable()();
  TextColumn get memoryNote => text().nullable()();
  TextColumn get url => text().nullable()();
  TextColumn get customFieldsJson => text().nullable()();
  RealColumn get layoutX => real().nullable()();
  RealColumn get layoutY => real().nullable()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();
  TextColumn get deleteBatchId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

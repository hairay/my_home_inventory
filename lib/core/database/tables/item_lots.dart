import 'package:drift/drift.dart';

import 'items.dart';

/// Drift mirror of the `item_lots` DDL in `schema_sql.dart`.
///
/// One row per purchase batch: quantity, unit price and expiry date.
class ItemLots extends Table {
  TextColumn get id => text()();
  TextColumn get itemId =>
      text().references(Items, #id, onDelete: KeyAction.cascade)();

  /// CHECK (quantity >= 0) lives in the DDL.
  RealColumn get quantity => real().withDefault(const Constant(1))();
  RealColumn get price => real().nullable()();
  TextColumn get purchaseDate => text().nullable()();
  TextColumn get expiryDate => text().nullable()();

  /// 0/1 in SQL; the CHECK constraint lives in the DDL.
  BoolColumn get expiryNeedsConfirm =>
      boolean().withDefault(const Constant(false))();

  /// 'HIGH' | 'MEDIUM' | 'LOW' or NULL; mapped by [OcrConfidenceStorage].
  TextColumn get ocrConfidence => text().nullable()();
  TextColumn get snoozeUntil => text().nullable()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();
  TextColumn get deleteBatchId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

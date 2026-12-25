import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';
import 'package:my_home_inventory/core/utils/clock.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';

import '../domain/item_repository.dart';

/// Drift-backed [ItemRepository].
///
/// Every mutation runs in a single transaction together with its
/// `inventory_logs` audit row and the FTS refresh; all values are bound via
/// [Variable] or Drift's typed companions (never interpolated SQL).
class DriftItemRepository implements ItemRepository {
  DriftItemRepository(this._db, {Clock? clock})
    : _clock = clock ?? const SystemClock();

  final AppDatabase _db;
  final Clock _clock;
  static const Uuid _uuid = Uuid();

  @override
  Future<Item> createItem({
    required String nodeId,
    required String name,
    String? barcode,
    String? notes,
    String? unit,
    double? minQuantity,
    int? remindDaysBefore,
  }) async {
    final trimmedName = _requireTrimmedName(name);
    _validateMinQuantity(minQuantity);
    _validateRemindDaysBefore(remindDaysBefore);
    return _db.transaction(() async {
      final node = await _getNodeRow(nodeId);
      if (node == null || node.deletedAt != null) {
        throw EntityNotFoundException('Node', nodeId);
      }
      final itemId = _uuid.v4();
      final now = _clock.now().millisecondsSinceEpoch;
      await _db
          .into(_db.items)
          .insert(
            ItemsCompanion.insert(
              id: itemId,
              nodeId: nodeId,
              name: trimmedName,
              barcode: Value(barcode),
              notes: Value(notes),
              unit: Value(unit),
              minQuantity: Value(minQuantity),
              remindDaysBefore: Value(remindDaysBefore),
              updatedAt: now,
            ),
          );
      await _writeLog(
        itemId: itemId,
        actionType: InventoryActionType.create.storageValue,
        createdAt: now,
      );
      // New item is searchable immediately (no rebuild needed).
      await syncItemFts(_db, itemId);
      return _requireItemRow(itemId);
    });
  }

  @override
  Future<void> updateItem(
    String itemId, {
    String? name,
    String? notes,
    String? barcode,
    String? unit,
    double? minQuantity,
    int? remindDaysBefore,
  }) async {
    // Validate arguments up front so a rejection never opens a transaction.
    final trimmedName = name == null ? null : _requireTrimmedName(name);
    _validateMinQuantity(minQuantity);
    _validateRemindDaysBefore(remindDaysBefore);
    final companion = ItemsCompanion(
      name: trimmedName == null ? const Value.absent() : Value(trimmedName),
      notes: notes == null ? const Value.absent() : Value(notes),
      barcode: barcode == null ? const Value.absent() : Value(barcode),
      unit: unit == null ? const Value.absent() : Value(unit),
      minQuantity: minQuantity == null
          ? const Value.absent()
          : Value(minQuantity),
      remindDaysBefore: remindDaysBefore == null
          ? const Value.absent()
          : Value(remindDaysBefore),
    );
    await _db.transaction(() async {
      final item = await _getItemRow(itemId);
      if (item == null || item.deletedAt != null) {
        throw EntityNotFoundException('Item', itemId);
      }
      final now = _clock.now().millisecondsSinceEpoch;
      await (_db.update(_db.items)..where((tbl) => tbl.id.equals(itemId)))
          .write(companion.copyWith(updatedAt: Value(now)));
      await _writeLog(
        itemId: itemId,
        actionType: InventoryActionType.update.storageValue,
        createdAt: now,
      );
      await syncItemFts(_db, itemId);
    });
  }

  @override
  Future<void> moveItem(String itemId, String newNodeId) async {
    await _db.transaction(() async {
      final item = await _getItemRow(itemId);
      if (item == null || item.deletedAt != null) {
        throw EntityNotFoundException('Item', itemId);
      }
      final node = await _getNodeRow(newNodeId);
      if (node == null || node.deletedAt != null) {
        throw EntityNotFoundException('Node', newNodeId);
      }
      // Moving into the current node is a no-op: no write, no updated_at
      // bump, no MOVE log (same rule as NodeRepository.moveNode).
      if (item.nodeId == newNodeId) {
        return;
      }
      final now = _clock.now().millisecondsSinceEpoch;
      await (_db.update(
        _db.items,
      )..where((tbl) => tbl.id.equals(itemId))).write(
        ItemsCompanion(nodeId: Value(newNodeId), updatedAt: Value(now)),
      );
      await _writeLog(
        itemId: itemId,
        actionType: InventoryActionType.move.storageValue,
        createdAt: now,
        fromNodeId: item.nodeId,
        toNodeId: newNodeId,
      );
      // The location breadcrumb changed, so the FTS row must be recomputed.
      await syncItemFts(_db, itemId);
    });
  }

  @override
  Future<Item?> getItem(String itemId) async {
    final item = await _getItemRow(itemId);
    if (item == null || item.deletedAt != null) {
      return null;
    }
    return item;
  }

  @override
  Future<List<Item>> findByBarcode(String barcode) {
    final trimmed = barcode.trim();
    if (trimmed.isEmpty) {
      return Future.value(const []);
    }
    return (_db.select(_db.items)
          ..where((tbl) => tbl.barcode.equals(trimmed))
          ..where((tbl) => tbl.deletedAt.isNull())
          ..orderBy([
            (tbl) => OrderingTerm.asc(tbl.name),
            (tbl) => OrderingTerm.asc(tbl.id),
          ]))
        .get();
  }

  @override
  Future<ItemLot> addLot(
    String itemId, {
    double quantity = 1,
    double? price,
    DateTime? purchaseDate,
    DateTime? expiryDate,
    bool expiryNeedsConfirm = false,
    OcrConfidence? ocrConfidence,
  }) async {
    if (quantity <= 0) {
      throw InvalidQuantityException('新增批次數量必須為正數（收到：$quantity）');
    }
    if (price != null && price < 0) {
      throw ArgumentError.value(price, 'price', '單價不得為負數');
    }
    return _db.transaction(() async {
      final item = await _getItemRow(itemId);
      if (item == null || item.deletedAt != null) {
        throw EntityNotFoundException('Item', itemId);
      }
      final lotId = _uuid.v4();
      final now = _clock.now().millisecondsSinceEpoch;
      await _db
          .into(_db.itemLots)
          .insert(
            ItemLotsCompanion.insert(
              id: lotId,
              itemId: itemId,
              quantity: Value(quantity),
              price: Value(price),
              purchaseDate: Value(
                purchaseDate == null ? null : formatIsoDate(purchaseDate),
              ),
              expiryDate: Value(
                expiryDate == null ? null : formatIsoDate(expiryDate),
              ),
              expiryNeedsConfirm: Value(expiryNeedsConfirm),
              ocrConfidence: Value(ocrConfidence?.storageValue),
              updatedAt: now,
            ),
          );
      await _writeLog(
        itemId: itemId,
        actionType: InventoryActionType.restock.storageValue,
        createdAt: now,
        lotId: lotId,
        quantityDelta: quantity,
      );
      return _requireLotRow(lotId);
    });
  }

  @override
  Future<void> consumeLot(String lotId, {double quantity = 1}) async {
    if (quantity <= 0) {
      throw InvalidQuantityException('扣減數量必須為正數（收到：$quantity）');
    }
    await _db.transaction(() async {
      await _consumeInTransaction(lotId, quantity);
    });
  }

  @override
  Future<void> markLotConsumed(String lotId) {
    // 讀取現值、「數量為 0 則無操作」的判斷與扣減在**同一交易**內完成，
    // 消除交易外先讀後扣的 TOCTOU 窗口。
    return _db.transaction(() async {
      final lot = await _getLotRow(lotId);
      if (lot == null || lot.deletedAt != null) {
        throw EntityNotFoundException('Lot', lotId);
      }
      if (lot.quantity == 0) {
        return;
      }
      await _consumeInTransaction(lotId, lot.quantity);
    });
  }

  /// 於呼叫端交易內扣減 [lotId]：交易內先讀現值檢查，資料庫不因無效扣減
  /// 而變動；DDL 的 CHECK (quantity >= 0) 為最後防線。
  Future<void> _consumeInTransaction(String lotId, double quantity) async {
    final lot = await _getLotRow(lotId);
    if (lot == null || lot.deletedAt != null) {
      throw EntityNotFoundException('Lot', lotId);
    }
    final newQuantity = lot.quantity - quantity;
    if (newQuantity < 0) {
      throw InvalidQuantityException('批次現有數量 ${lot.quantity} 不足以扣減 $quantity');
    }
    final now = _clock.now().millisecondsSinceEpoch;
    await (_db.update(
      _db.itemLots,
    )..where((tbl) => tbl.id.equals(lotId))).write(
      ItemLotsCompanion(quantity: Value(newQuantity), updatedAt: Value(now)),
    );
    await _writeLog(
      itemId: lot.itemId,
      actionType: InventoryActionType.consume.storageValue,
      createdAt: now,
      lotId: lotId,
      quantityDelta: -quantity,
    );
  }

  @override
  Future<void> adjustLotQuantity(String lotId, double newQuantity) async {
    if (newQuantity < 0) {
      throw InvalidQuantityException('數量不得為負數（收到：$newQuantity）');
    }
    await _db.transaction(() async {
      final lot = await _getLotRow(lotId);
      if (lot == null || lot.deletedAt != null) {
        throw EntityNotFoundException('Lot', lotId);
      }
      final now = _clock.now().millisecondsSinceEpoch;
      await (_db.update(
        _db.itemLots,
      )..where((tbl) => tbl.id.equals(lotId))).write(
        ItemLotsCompanion(quantity: Value(newQuantity), updatedAt: Value(now)),
      );
      await _writeLog(
        itemId: lot.itemId,
        actionType: InventoryActionType.adjust.storageValue,
        createdAt: now,
        lotId: lotId,
        quantityDelta: newQuantity - lot.quantity,
      );
    });
  }

  @override
  Future<List<ItemLot>> activeLots(String itemId) {
    return _activeLotsQuery(itemId).get();
  }

  @override
  Stream<List<Item>> watchItemsInNode(String nodeId) {
    return (_db.select(_db.items)
          ..where((tbl) => tbl.nodeId.equals(nodeId))
          ..where((tbl) => tbl.deletedAt.isNull())
          ..orderBy([
            (tbl) => OrderingTerm.asc(tbl.name),
            (tbl) => OrderingTerm.asc(tbl.id),
          ]))
        .watch();
  }

  @override
  Stream<Item?> watchItem(String itemId) {
    final query = _db.select(_db.items)..where((tbl) => tbl.id.equals(itemId));
    return query.watchSingleOrNull().map(
      (Item? item) => (item == null || item.deletedAt != null) ? null : item,
    );
  }

  @override
  Stream<List<ItemLot>> watchActiveLots(String itemId) {
    return _activeLotsQuery(itemId).watch();
  }

  /// Active lots of [itemId] in FEFO order; shared by [activeLots] and
  /// [watchActiveLots] so both always agree on ordering.
  SimpleSelectStatement<$ItemLotsTable, ItemLot> _activeLotsQuery(
    String itemId,
  ) {
    return _db.select(_db.itemLots)
      ..where((tbl) => tbl.itemId.equals(itemId))
      ..where((tbl) => tbl.deletedAt.isNull())
      // FEFO: expiry ascending; lots without an expiry date go last.
      ..orderBy([
        (tbl) => OrderingTerm(
          expression: tbl.expiryDate.isNull(),
          mode: OrderingMode.asc,
        ),
        (tbl) => OrderingTerm.asc(tbl.expiryDate),
        (tbl) => OrderingTerm.asc(tbl.id),
      ]);
  }

  @override
  Future<double> totalQuantity(String itemId) async {
    final row = await _db
        .customSelect(
          'SELECT COALESCE(SUM(quantity), 0) AS total '
          'FROM item_lots WHERE item_id = ? AND deleted_at IS NULL',
          variables: [Variable.withString(itemId)],
          readsFrom: {_db.itemLots},
        )
        .getSingle();
    return row.read<double>('total');
  }

  // -- validation helpers ---------------------------------------------------

  String _requireTrimmedName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(name, 'name', '品項名稱不得為空白');
    }
    return trimmed;
  }

  void _validateMinQuantity(double? minQuantity) {
    if (minQuantity != null && minQuantity < 0) {
      throw ArgumentError.value(minQuantity, 'minQuantity', '最低庫存不得為負數');
    }
  }

  void _validateRemindDaysBefore(int? remindDaysBefore) {
    if (remindDaysBefore != null &&
        (remindDaysBefore < 1 || remindDaysBefore > 30)) {
      throw ArgumentError.value(
        remindDaysBefore,
        'remindDaysBefore',
        '提前提醒天數僅接受 1–30',
      );
    }
  }

  // -- row helpers ----------------------------------------------------------

  Future<Node?> _getNodeRow(String id) {
    return (_db.select(
      _db.nodes,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
  }

  Future<Item?> _getItemRow(String id) {
    return (_db.select(
      _db.items,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
  }

  Future<ItemLot?> _getLotRow(String id) {
    return (_db.select(
      _db.itemLots,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
  }

  Future<Item> _requireItemRow(String id) async {
    final item = await _getItemRow(id);
    if (item == null) {
      throw EntityNotFoundException('Item', id);
    }
    return item;
  }

  Future<ItemLot> _requireLotRow(String id) async {
    final lot = await _getLotRow(id);
    if (lot == null) {
      throw EntityNotFoundException('Lot', id);
    }
    return lot;
  }

  Future<void> _writeLog({
    required String itemId,
    required String actionType,
    required int createdAt,
    String? lotId,
    double? quantityDelta,
    String? fromNodeId,
    String? toNodeId,
  }) {
    return _db
        .into(_db.inventoryLogs)
        .insert(
          InventoryLogsCompanion.insert(
            id: _uuid.v4(),
            itemId: itemId,
            actionType: actionType,
            createdAt: createdAt,
            lotId: Value(lotId),
            quantityDelta: Value(quantityDelta),
            fromNodeId: Value(fromNodeId),
            toNodeId: Value(toNodeId),
          ),
        );
  }
}

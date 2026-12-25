import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';
import 'package:my_home_inventory/core/utils/clock.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';

import '../domain/fefo_selector.dart';
import '../domain/item_patch.dart';
import '../domain/item_repository.dart';
import '../domain/item_summary.dart';
import '../domain/lot_draft.dart';
import '../domain/lot_patch.dart';
import '../domain/quantity_change.dart';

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
    LotDraft? firstLot,
  }) async {
    final trimmedName = _requireTrimmedName(name);
    _validateMinQuantity(minQuantity);
    _validateRemindDaysBefore(remindDaysBefore);
    // firstLot 於進交易前驗證（契約同 addLot）：任何拒絕都不會建立物品
    // 或批次（M5 全有或全無，避免兩步建立留下孤兒物品）。
    _validateFirstLot(firstLot);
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
      if (firstLot != null) {
        await _insertLotInTransaction(
          itemId,
          quantity: firstLot.quantity,
          price: firstLot.price,
          purchaseDate: firstLot.purchaseDate,
          expiryDate: firstLot.expiryDate,
          createdAt: now,
        );
      }
      // New item is searchable immediately (no rebuild needed).
      await syncItemFts(_db, itemId);
      return _requireItemRow(itemId);
    });
  }

  /// firstLot 的進交易前驗證：數量須為正的有限數、單價不得為負。
  void _validateFirstLot(LotDraft? draft) {
    final LotDraft? value = draft;
    if (value == null) {
      return;
    }
    if (value.quantity <= 0 || !value.quantity.isFinite) {
      throw InvalidQuantityException('新增批次數量必須為正數（收到：${value.quantity}）');
    }
    final double? price = value.price;
    if (price != null && (price < 0 || !price.isFinite)) {
      throw ArgumentError.value(price, 'price', '單價不得為負數且必須為有限值');
    }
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
  }) {
    // 舊簽名「null = 不變更」委派為 patch 的 Value.absent()；行為不變
    // （既有測試全綠）。「清空為 null」與其餘欄位請改用 patchItem。
    return patchItem(
      itemId,
      ItemPatch(
        name: name == null ? const Value.absent() : Value(name),
        notes: notes == null ? const Value.absent() : Value(notes),
        barcode: barcode == null ? const Value.absent() : Value(barcode),
        unit: unit == null ? const Value.absent() : Value(unit),
        minQuantity: minQuantity == null
            ? const Value.absent()
            : Value(minQuantity),
        remindDaysBefore: remindDaysBefore == null
            ? const Value.absent()
            : Value(remindDaysBefore),
      ),
    );
  }

  @override
  Future<void> patchItem(String itemId, ItemPatch patch) async {
    // Validate arguments up front so a rejection never opens a transaction.
    final String? trimmedName = patch.name.present
        ? _requireTrimmedName(patch.name.value)
        : null;
    final double? minQuantity = patch.minQuantity.present
        ? patch.minQuantity.value
        : null;
    _validateMinQuantity(minQuantity);
    final int? remindDaysBefore = patch.remindDaysBefore.present
        ? patch.remindDaysBefore.value
        : null;
    _validateRemindDaysBefore(remindDaysBefore);

    final ItemsCompanion companion = ItemsCompanion(
      name: trimmedName == null ? const Value.absent() : Value(trimmedName),
      notes: patch.notes,
      barcode: patch.barcode,
      unit: patch.unit,
      url: patch.url,
      loanedTo: patch.loanedTo,
      minQuantity: patch.minQuantity,
      remindDaysBefore: patch.remindDaysBefore,
      warrantyDate: _absentableIsoDate(patch.warrantyDate),
      loanedDate: _absentableIsoDate(patch.loanedDate),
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
  Future<void> updateLot(String lotId, LotPatch patch) async {
    // 進交易前驗證：單價須為非負的有限值（null = 清空，合法）。
    if (patch.price.present && patch.price.value != null) {
      final double price = patch.price.value!;
      if (price < 0 || !price.isFinite) {
        throw ArgumentError.value(price, 'price', '單價不得為負數且必須為有限值');
      }
    }
    final List<String> changedFields = <String>[
      if (patch.expiryDate.present) 'expiry_date',
      if (patch.expiryNeedsConfirm.present) 'expiry_needs_confirm',
      if (patch.price.present) 'price',
      if (patch.purchaseDate.present) 'purchase_date',
    ];
    final ItemLotsCompanion companion = ItemLotsCompanion(
      expiryDate: _absentableIsoDate(patch.expiryDate),
      expiryNeedsConfirm: patch.expiryNeedsConfirm,
      price: patch.price,
      purchaseDate: _absentableIsoDate(patch.purchaseDate),
    );
    await _db.transaction(() async {
      final lot = await _getLotRow(lotId);
      if (lot == null || lot.deletedAt != null) {
        throw EntityNotFoundException('Lot', lotId);
      }
      final now = _clock.now().millisecondsSinceEpoch;
      await (_db.update(_db.itemLots)..where((tbl) => tbl.id.equals(lotId)))
          .write(companion.copyWith(updatedAt: Value(now)));
      await _writeLog(
        itemId: lot.itemId,
        actionType: InventoryActionType.update.storageValue,
        createdAt: now,
        lotId: lotId,
        note: changedFields.join(','),
      );
    });
  }

  @override
  Future<void> confirmLotExpiry(String lotId) async {
    await _db.transaction(() async {
      final lot = await _getLotRow(lotId);
      if (lot == null || lot.deletedAt != null) {
        throw EntityNotFoundException('Lot', lotId);
      }
      final now = _clock.now().millisecondsSinceEpoch;
      await (_db.update(
        _db.itemLots,
      )..where((tbl) => tbl.id.equals(lotId))).write(
        ItemLotsCompanion(
          expiryNeedsConfirm: const Value(false),
          updatedAt: Value(now),
        ),
      );
      await _writeLog(
        itemId: lot.itemId,
        actionType: InventoryActionType.update.storageValue,
        createdAt: now,
        lotId: lotId,
        note: 'confirm_expiry',
      );
    });
  }

  @override
  Stream<List<InventoryLog>> watchLogs(String itemId, {int limit = 100}) {
    return (_db.select(_db.inventoryLogs)
          ..where((tbl) => tbl.itemId.equals(itemId))
          // 最新在前；同一毫秒（FixedClock 測試）以插入順序（rowid）收尾，
          // 後寫入者在前，順序完全穩定。
          ..orderBy(<OrderClauseGenerator<$InventoryLogsTable>>[
            (tbl) => OrderingTerm.desc(tbl.createdAt),
            (tbl) => OrderingTerm.desc(tbl.rowId),
          ])
          ..limit(limit))
        .watch();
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
    if (quantity <= 0 || !quantity.isFinite) {
      throw InvalidQuantityException('新增批次數量必須為正數（收到：$quantity）');
    }
    if (price != null && (price < 0 || !price.isFinite)) {
      throw ArgumentError.value(price, 'price', '單價不得為負數且必須為有限值');
    }
    return _db.transaction(() async {
      final item = await _getItemRow(itemId);
      if (item == null || item.deletedAt != null) {
        throw EntityNotFoundException('Item', itemId);
      }
      return _insertLotInTransaction(
        itemId,
        quantity: quantity,
        price: price,
        purchaseDate: purchaseDate,
        expiryDate: expiryDate,
        expiryNeedsConfirm: expiryNeedsConfirm,
        ocrConfidence: ocrConfidence,
        createdAt: _clock.now().millisecondsSinceEpoch,
      );
    });
  }

  /// 於呼叫端交易內新增批次並寫入 `RESTOCK` log（delta +quantity）。
  ///
  /// 供 [addLot] 與 `createItem`（firstLot，M5 同交易建立）重用。
  Future<ItemLot> _insertLotInTransaction(
    String itemId, {
    required double quantity,
    double? price,
    DateTime? purchaseDate,
    DateTime? expiryDate,
    bool expiryNeedsConfirm = false,
    OcrConfidence? ocrConfidence,
    required int createdAt,
  }) async {
    final lotId = _uuid.v4();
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
            updatedAt: createdAt,
          ),
        );
    await _writeLog(
      itemId: itemId,
      actionType: InventoryActionType.restock.storageValue,
      createdAt: createdAt,
      lotId: lotId,
      quantityDelta: quantity,
    );
    return _requireLotRow(lotId);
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
  Future<QuantityChange?> markLotConsumed(String lotId) {
    // 讀取現值、「數量為 0 則無操作」的判斷與扣減在**同一交易**內完成，
    // 消除交易外先讀後扣的 TOCTOU 窗口（m3）。
    return _db.transaction(() async {
      final lot = await _getLotRow(lotId);
      if (lot == null || lot.deletedAt != null) {
        throw EntityNotFoundException('Lot', lotId);
      }
      if (lot.quantity == 0) {
        // no-op：不寫資料庫也不寫 log，回 null 告知呼叫端沒有實際異動。
        return null;
      }
      final double previous = lot.quantity;
      final now = _clock.now().millisecondsSinceEpoch;
      await (_db.update(
        _db.itemLots,
      )..where((tbl) => tbl.id.equals(lotId))).write(
        ItemLotsCompanion(quantity: const Value(0), updatedAt: Value(now)),
      );
      await _writeLog(
        itemId: lot.itemId,
        actionType: InventoryActionType.consume.storageValue,
        createdAt: now,
        lotId: lotId,
        quantityDelta: -previous,
      );
      return QuantityChange(
        lotId: lotId,
        previousQuantity: previous,
        newQuantity: 0,
      );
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
  Future<QuantityChange> adjustLotQuantity(
    String lotId,
    double newQuantity, {
    String? note,
  }) async {
    if (newQuantity < 0) {
      throw InvalidQuantityException('數量不得為負數（收到：$newQuantity）');
    }
    return _db.transaction(() async {
      final lot = await _getLotRow(lotId);
      if (lot == null || lot.deletedAt != null) {
        throw EntityNotFoundException('Lot', lotId);
      }
      final double previous = lot.quantity;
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
        quantityDelta: newQuantity - previous,
        note: note,
      );
      return QuantityChange(
        lotId: lotId,
        previousQuantity: previous,
        newQuantity: newQuantity,
      );
    });
  }

  @override
  Future<ItemLot?> getLot(String lotId) async {
    final lot = await _getLotRow(lotId);
    if (lot == null || lot.deletedAt != null) {
      return null;
    }
    return lot;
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

  @override
  Stream<List<ItemSummary>> watchItemSummariesInNode(String nodeId) {
    // SQL 端聚合：LEFT JOIN 作用中且 quantity > 0 的批次，總量取 SUM
    // （無批次為 0）、最早到期取 MIN（無此類批次為 NULL，即 0 庫存批次
    // 不參與計算）。typed join 查詢的欄位全部由 Drift 綁定，無字串拼
    // SQL。
    //
    // 到期日為 `formatIsoDate` 寫入的 `'YYYY-MM-DD'`；讀取以
    // [tryParseIsoDateLenient] 寬容解析（M4）：壞值上報並視為無到期日，
    // 不讓單筆歷史壞資料使整個彙整 stream 進入錯誤狀態。
    final Expression<double> totalQuantity = _db.itemLots.quantity.sum();
    final Expression<String> earliestExpiry = _db.itemLots.expiryDate.min();
    final query =
        _db.select(_db.items).join([
            leftOuterJoin(
              _db.itemLots,
              _db.itemLots.itemId.equalsExp(_db.items.id) &
                  _db.itemLots.deletedAt.isNull() &
                  _db.itemLots.quantity.isBiggerThanValue(0),
            ),
          ])
          ..where(_db.items.nodeId.equals(nodeId))
          ..where(_db.items.deletedAt.isNull())
          ..addColumns(<Expression<Object>>[totalQuantity, earliestExpiry])
          ..groupBy(<Expression<Object>>[_db.items.id])
          ..orderBy(<OrderingTerm>[
            OrderingTerm.asc(_db.items.name),
            OrderingTerm.asc(_db.items.id),
          ]);
    return query.watch().map(
      (List<TypedResult> rows) => rows
          .map(
            (TypedResult row) => ItemSummary(
              item: row.readTable(_db.items),
              totalQuantity: row.read(totalQuantity) ?? 0,
              earliestExpiry: tryParseIsoDateLenient(row.read(earliestExpiry)),
            ),
          )
          .toList(),
    );
  }

  @override
  Future<QuantityChange> consumeOneFefo(String itemId) {
    return _db.transaction(() async {
      final List<ItemLot> lots = await _activeLotsQuery(itemId).get();
      final ItemLot? lot = pickForConsume(lots);
      if (lot == null) {
        // 不自動建立批次：無可扣減批次時明確失敗（m2 專屬例外，UI 引導
        // 「新增批次」），資料庫不變。
        throw const NoLotAvailableException('沒有可扣減的批次');
      }
      final QuantityChange change = QuantityChange(
        lotId: lot.id,
        previousQuantity: lot.quantity,
        newQuantity: lot.quantity - 1,
      );
      await _consumeInTransaction(lot.id, 1);
      return change;
    });
  }

  @override
  Future<QuantityChange> restockOne(String itemId) {
    return _db.transaction(() async {
      final List<ItemLot> lots = await _activeLotsQuery(itemId).get();
      final ItemLot? lot = pickForRestock(lots);
      if (lot == null) {
        throw const NoLotAvailableException('尚無批次，請先新增批次');
      }
      final QuantityChange change = QuantityChange(
        lotId: lot.id,
        previousQuantity: lot.quantity,
        newQuantity: lot.quantity + 1,
      );
      final now = _clock.now().millisecondsSinceEpoch;
      await (_db.update(
        _db.itemLots,
      )..where((tbl) => tbl.id.equals(lot.id))).write(
        ItemLotsCompanion(
          quantity: Value(change.newQuantity),
          updatedAt: Value(now),
        ),
      );
      await _writeLog(
        itemId: itemId,
        actionType: InventoryActionType.restock.storageValue,
        createdAt: now,
        lotId: lot.id,
        quantityDelta: 1,
      );
      return change;
    });
  }

  @override
  Future<void> undoQuantityChange(QuantityChange change) {
    return adjustLotQuantity(
      change.lotId,
      change.previousQuantity,
      note: 'undo',
    );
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
    if (minQuantity != null && (minQuantity < 0 || !minQuantity.isFinite)) {
      throw ArgumentError.value(minQuantity, 'minQuantity', '最低庫存不得為負數且必須為有限值');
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

  // -- patch helpers --------------------------------------------------------

  /// patch 的 `Value<DateTime?>` → companion 的 `Value<String?>`：
  /// present 的日期一律經 [formatIsoDate] 儲存（含 null = 清空）。
  static Value<String?> _absentableIsoDate(Value<DateTime?> value) {
    if (!value.present) {
      return const Value.absent();
    }
    final DateTime? date = value.value;
    return Value(date == null ? null : formatIsoDate(date));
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
    String? note,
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
            note: Value(note),
          ),
        );
  }
}

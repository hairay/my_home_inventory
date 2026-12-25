import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';
import 'package:my_home_inventory/features/items/domain/item_patch.dart';
import 'package:my_home_inventory/features/items/domain/lot_draft.dart';
import 'package:my_home_inventory/features/items/domain/lot_patch.dart';
import 'package:my_home_inventory/features/items/domain/item_summary.dart';
import 'package:my_home_inventory/features/items/domain/quantity_change.dart';

/// Repository contract for items and their lots (品項與批次).
///
/// Per the Phase 1 design decision the interface returns Drift data classes
/// ([Item], [ItemLot]) directly; a separate domain entity layer is only
/// introduced when a feature actually needs one.
///
/// Every mutating method runs in a single transaction and writes an
/// `inventory_logs` audit row (id, item_id, action_type, created_at;
/// quantity actions additionally carry lot_id and quantity_delta).
abstract class ItemRepository {
  /// Creates an active item inside the active node [nodeId].
  ///
  /// The name is trimmed and must not be empty; `remindDaysBefore` must be
  /// within 1–30 and `minQuantity` must not be negative (ArgumentError).
  /// The item is immediately searchable: its FTS row is created in the same
  /// transaction, together with a `CREATE` audit log.
  ///
  /// When [firstLot] is provided, the first lot is created in the **same
  /// transaction** with its `RESTOCK` log — 全有或全無：any failure leaves
  /// neither the item nor the lot behind (no orphan items from the two-step
  /// creation flow).
  Future<Item> createItem({
    required String nodeId,
    required String name,
    String? barcode,
    String? notes,
    String? unit,
    double? minQuantity,
    int? remindDaysBefore,
    LotDraft? firstLot,
  });

  /// Updates the provided optional fields of [itemId] and bumps `updated_at`.
  ///
  /// Calling with **no** optional fields still bumps `updated_at` and writes
  /// one `UPDATE` audit log entry — deliberately kept so the audit trail
  /// records every save attempt.
  ///
  /// Runs in a single transaction with an `UPDATE` audit log and an FTS
  /// refresh (renames and note changes reflect in search immediately).
  ///
  /// Legacy nullable-argument semantics (`null` = unchanged) are preserved
  /// by delegating to [patchItem]; fields that cannot be expressed here
  /// (`url`、`warrantyDate`、`loanedTo`、`loanedDate`) 或「清空為 null」
  /// 一律改用 [patchItem]。
  Future<void> updateItem(
    String itemId, {
    String? name,
    String? notes,
    String? barcode,
    String? unit,
    double? minQuantity,
    int? remindDaysBefore,
  });

  /// Applies only the **present** fields of [patch] to [itemId] and bumps
  /// `updated_at` (單一交易；`UPDATE` log + `syncItemFts`).
  ///
  /// Semantics per field (Drift [Value]):
  ///
  /// * `Value.absent()` → 不變更（隱藏欄位的 patch 一律 absent，已存值
  ///   不被刪除，TC-UI-01）。
  /// * `Value(value)` → 設定為 [value]；非必填欄位以 `Value(null)` 清空。
  ///
  /// Validation mirrors [updateItem]（進交易前檢查，拒絕時資料庫不變）：
  /// 名稱 present 時 trim 後不得空白；`remindDaysBefore` present 且非
  /// null 時限 1–30；`minQuantity` present 且非 null 時須 ≥ 0 且有限。
  /// `url` 不驗證格式。日期欄位以 `formatIsoDate` 儲存 `'YYYY-MM-DD'`。
  /// 空白 patch（[ItemPatch.isEmpty]）沿用 [updateItem] 契約：仍 bump
  /// `updated_at` 並寫一筆 `UPDATE` log。
  Future<void> patchItem(String itemId, ItemPatch patch);

  /// Applies only the **present** fields of [patch] to the lot [lotId]
  /// (單一交易；`UPDATE` log 附 `lot_id`，note 列出變更的欄位名稱，
  /// 例如 `expiry_date,price`)。
  ///
  /// `price` present 且非 null 時須 ≥ 0 且有限（[ArgumentError]）；
  /// 日期以 `formatIsoDate` 儲存。驗證失敗時資料庫不變。
  /// 空白 patch（[LotPatch.isEmpty]）沿用 [patchItem]／[updateItem] 的
  /// 契約：仍 bump `updated_at` 並寫一筆 UPDATE log（note 為空字串）。
  Future<void> updateLot(String lotId, LotPatch patch);

  /// Marks the lot's expiry date as confirmed by the user:
  /// `expiry_needs_confirm = false`（`UPDATE` log，note `confirm_expiry`）。
  ///
  /// PRD §6.1：OCR 結果一律 `needs_confirm`，經使用者確認後歸 0。
  Future<void> confirmLotExpiry(String lotId);

  /// Live query of [itemId]'s audit logs, **newest first** (`created_at`
  /// descending, insertion order as the tie-breaker), at most [limit] rows.
  Stream<List<InventoryLog>> watchLogs(String itemId, {int limit = 100});

  /// Moves [itemId] into the active node [newNodeId].
  ///
  /// Single transaction: updates `node_id`, writes a `MOVE` log with
  /// `from_node_id`/`to_node_id` and refreshes the FTS `location_path`.
  /// Moving to the item's current node is a no-op (same rule as
  /// NodeRepository.moveNode).
  Future<void> moveItem(String itemId, String newNodeId);

  /// Returns the active item with [itemId], or null when it is missing or
  /// soft-deleted.
  Future<Item?> getItem(String itemId);

  /// Returns active items whose `barcode` matches [barcode] (trimmed),
  /// ordered by `name, id` for a stable pick-list when several items share
  /// one barcode (TC-BAR-03). An empty trimmed barcode yields `[]`.
  Future<List<Item>> findByBarcode(String barcode);

  /// Adds a new lot (purchase batch) to the active item [itemId].
  ///
  /// `quantity` defaults to 1 and must be positive; `price` must not be
  /// negative. Dates are stored as `'YYYY-MM-DD'` via the ISO date helper,
  /// and [ocrConfidence] via its uppercase storage value. A `RESTOCK` log
  /// with `quantity_delta = +quantity` is written in the same transaction.
  Future<ItemLot> addLot(
    String itemId, {
    double quantity,
    double? price,
    DateTime? purchaseDate,
    DateTime? expiryDate,
    bool expiryNeedsConfirm,
    OcrConfidence? ocrConfidence,
  });

  /// Consumes [quantity] units from exactly one lot [lotId] (TC-LOT-01:
  /// 左滑用完只扣目標批次).
  ///
  /// The current quantity is read and checked inside the transaction: a
  /// non-positive quantity or an over-consumption throws
  /// [InvalidQuantityException] and leaves the database unchanged (the
  /// `quantity >= 0` CHECK constraint is the last line of defence). Writes a
  /// `CONSUME` log with `quantity_delta = -quantity`.
  Future<void> consumeLot(String lotId, {double quantity});

  /// Consumes the lot's entire current quantity and returns the change
  /// (previousQuantity read **inside** the transaction) for Undo. A lot
  /// already at zero is a no-op: returns null without writing (no log).
  Future<QuantityChange?> markLotConsumed(String lotId);

  /// Sets the lot's quantity to [newQuantity] (must not be negative) and
  /// writes an `ADJUST` log with `quantity_delta = new - old`. [note] is
  /// stored in the log's `note` column (e.g. `'undo'` for restores);
  /// omitting it keeps the log's note null, which is fully backwards
  /// compatible with Phase 1 callers. The previous quantity is read
  /// **inside** the transaction and returned as a [QuantityChange] for
  /// Undo.
  Future<QuantityChange> adjustLotQuantity(
    String lotId,
    double newQuantity, {
    String? note,
  });

  /// Returns the active lot with [lotId], or null when it is missing or
  /// soft-deleted. Used by the application layer to build a
  /// [QuantityChange] around `markLotConsumed` / `adjustLotQuantity`.
  Future<ItemLot?> getLot(String lotId);

  /// Active lots of [itemId] ordered by expiry date ascending; lots without
  /// an expiry date sort last (FEFO reading order).
  Future<List<ItemLot>> activeLots(String itemId);

  /// Live query of the active items inside [nodeId], ordered by `name, id`.
  Stream<List<Item>> watchItemsInNode(String nodeId);

  /// Live query of the active item with [itemId]; emits null when it is
  /// missing or soft-deleted.
  Stream<Item?> watchItem(String itemId);

  /// Live query of the active lots of [itemId], same ordering as
  /// [activeLots] (FEFO).
  Stream<List<ItemLot>> watchActiveLots(String itemId);

  /// Sum of the quantities of [itemId]'s active lots; 0 when it has none.
  Future<double> totalQuantity(String itemId);

  /// Live query of the active items inside [nodeId] with aggregated lot
  /// info ([ItemSummary]): total quantity across active lots and the
  /// earliest expiry among **positive-quantity** lots. Aggregation happens
  /// in SQL (LEFT JOIN on active `item_lots`), results are ordered by
  /// `name, id`, and a new list is emitted whenever items or lots change.
  Stream<List<ItemSummary>> watchItemSummariesInNode(String nodeId);

  /// 快速 −（FEFO）：在單一交易內讀取 [itemId] 的作用中批次、以 FEFO
  /// 規則選出「最早到期且有庫存」的批次並扣 1 件，寫入 `CONSUME` log
  /// （delta −1、附 lot_id）。回傳實際異動供 Undo。
  ///
  /// 沒有任何可扣減的批次（無批次或全部 0 庫存）時拋出
  /// [NoLotAvailableException]（訊息「沒有可扣減的批次」），資料庫不變。
  Future<QuantityChange> consumeOneFefo(String itemId);

  /// 快速 ＋：在單一交易內選出「無到期日優先，否則最晚到期」的作用中
  /// 批次並加 1 件，寫入 `RESTOCK` log（delta +1、附 lot_id）。回傳實際
  /// 異動供 Undo。
  ///
  /// 物品沒有任何作用中批次時拋出 [NoLotAvailableException]
  /// （訊息「尚無批次，請先新增批次」），資料庫不變。
  Future<QuantityChange> restockOne(String itemId);

  /// 還原一次數量異動：把 [change.lotId] 的數量設回
  /// [change.previousQuantity]，並寫入一筆 note 為 `undo` 的 `ADJUST`
  /// log（保留完整稽核軌跡）。
  Future<void> undoQuantityChange(QuantityChange change);
}

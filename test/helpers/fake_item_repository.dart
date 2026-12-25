import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';
import 'package:my_home_inventory/features/items/domain/due_card.dart';
import 'package:my_home_inventory/features/items/domain/item_patch.dart';
import 'package:my_home_inventory/features/items/domain/item_repository.dart';
import 'package:my_home_inventory/features/items/domain/lot_draft.dart';
import 'package:my_home_inventory/features/items/domain/lot_patch.dart';
import 'package:my_home_inventory/features/items/domain/quantity_change.dart';

/// 記錄與可設定的假 [ItemRepository]：僅提供每日彙整排程器所需的兩個
/// live query（到期候選、低庫存），其餘能力未提供，呼叫即拋出，避免
/// 測試誤用（與 `CountingTrashRepository` 同一風格）。
///
/// * [candidates]／[lowStock] 為下次查詢回傳的資料；測試改寫後再次
///   呼叫排程器即可驗證「資料變動後重排的內容更新」。
/// * [candidatesError]／[lowStockError] 非 null 時對應查詢一律拋出
///   該例外（模擬 repository 失敗）。
final class FakeItemRepository implements ItemRepository {
  FakeItemRepository({
    List<DueLotCandidate> candidates = const <DueLotCandidate>[],
    List<LowStockItem> lowStock = const <LowStockItem>[],
    Object? candidatesError,
    Object? lowStockError,
  }) : this._(candidates, lowStock, candidatesError, lowStockError);

  FakeItemRepository._(
    this._candidates,
    this._lowStock,
    this._candidatesError,
    this._lowStockError,
  );

  List<DueLotCandidate> _candidates;
  List<LowStockItem> _lowStock;
  Object? _candidatesError;
  Object? _lowStockError;

  int dueLotCandidateQueries = 0;
  int lowStockQueries = 0;

  set candidates(List<DueLotCandidate> value) => _candidates = value;
  set lowStock(List<LowStockItem> value) => _lowStock = value;
  set candidatesError(Object? value) => _candidatesError = value;
  set lowStockError(Object? value) => _lowStockError = value;

  Never _unsupported() => throw StateError('測試假實作未提供此能力');

  @override
  Stream<List<DueLotCandidate>> watchDueLotCandidates({
    required String todayIso,
  }) async* {
    dueLotCandidateQueries++;
    final Object? error = _candidatesError;
    if (error != null) {
      throw error;
    }
    yield _candidates;
  }

  @override
  Stream<List<LowStockItem>> watchLowStockItems() async* {
    lowStockQueries++;
    final Object? error = _lowStockError;
    if (error != null) {
      throw error;
    }
    yield _lowStock;
  }

  @override
  Never createItem({
    required String nodeId,
    required String name,
    String? barcode,
    String? notes,
    String? unit,
    double? minQuantity,
    int? remindDaysBefore,
    LotDraft? firstLot,
  }) => _unsupported();

  @override
  Never updateItem(
    String itemId, {
    String? name,
    String? notes,
    String? barcode,
    String? unit,
    double? minQuantity,
    int? remindDaysBefore,
  }) => _unsupported();

  @override
  Never patchItem(String itemId, ItemPatch patch) => _unsupported();

  @override
  Never updateLot(String lotId, LotPatch patch) => _unsupported();

  @override
  Never confirmLotExpiry(String lotId) => _unsupported();

  @override
  Never watchLogs(String itemId, {int limit = 100}) => _unsupported();

  @override
  Never moveItem(String itemId, String newNodeId) => _unsupported();

  @override
  Never getItem(String itemId) => _unsupported();

  @override
  Never findByBarcode(String barcode) => _unsupported();

  @override
  Never addLot(
    String itemId, {
    double quantity = 1,
    double? price,
    DateTime? purchaseDate,
    DateTime? expiryDate,
    bool expiryNeedsConfirm = true,
    OcrConfidence? ocrConfidence,
  }) => _unsupported();

  @override
  Never consumeLot(String lotId, {double quantity = 1}) => _unsupported();

  @override
  Never markLotConsumed(String lotId) => _unsupported();

  @override
  Never adjustLotQuantity(String lotId, double newQuantity, {String? note}) =>
      _unsupported();

  @override
  Never getLot(String lotId) => _unsupported();

  @override
  Never activeLots(String itemId) => _unsupported();

  @override
  Never watchItemsInNode(String nodeId) => _unsupported();

  @override
  Never watchItem(String itemId) => _unsupported();

  @override
  Never watchActiveLots(String itemId) => _unsupported();

  @override
  Never totalQuantity(String itemId) => _unsupported();

  @override
  Never watchItemSummariesInNode(String nodeId) => _unsupported();

  @override
  Never consumeOneFefo(String itemId) => _unsupported();

  @override
  Never restockOne(String itemId) => _unsupported();

  @override
  Never undoQuantityChange(QuantityChange change) => _unsupported();

  @override
  Never snoozeLotUntil(String lotId, DateTime date) => _unsupported();

  @override
  Never clearSnooze(String lotId) => _unsupported();
}

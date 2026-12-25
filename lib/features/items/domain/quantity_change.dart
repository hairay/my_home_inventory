/// 單一批次的數量異動紀錄（快速 −／＋、批次調整與「用完」共用的
/// Undo 憑證）。
///
/// 呼叫端持有本物件後，把 Undo 提示的 SnackBar 動作交給
/// `QuickQuantityNotifier.undo`，由 `ItemRepository.undoQuantityChange`
/// 以一筆 note 為 `undo` 的 `ADJUST` 稽核紀錄還原數量，保留完整軌跡。
final class QuantityChange {
  /// 被異動的批次 id。
  final String lotId;

  /// 異動前的數量（Undo 的還原目標）。
  final double previousQuantity;

  /// 異動後的數量。
  final double newQuantity;

  const QuantityChange({
    required this.lotId,
    required this.previousQuantity,
    required this.newQuantity,
  });

  @override
  String toString() =>
      'QuantityChange(lotId: $lotId, $previousQuantity -> $newQuantity)';
}

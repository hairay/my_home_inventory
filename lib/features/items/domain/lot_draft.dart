/// 「新增物品」可選的第一個批次草稿：與物品主檔於**同一交易**內建立
/// （`CREATE` + `RESTOCK` 稽核紀錄），失敗時兩者皆不落庫（全有或全無），
/// 避免兩步建立（先物品後批次）在第二步失敗時留下無批次的孤兒物品。
final class LotDraft {
  /// 批次數量；必須為正數（repository 於進交易前驗證）。
  final double quantity;

  /// 到期日（可選，`'YYYY-MM-DD'` 儲存）。
  final DateTime? expiryDate;

  /// 單價（可選，不得為負）。
  final double? price;

  /// 購入日（可選）。
  final DateTime? purchaseDate;

  const LotDraft({
    required this.quantity,
    this.expiryDate,
    this.price,
    this.purchaseDate,
  });
}

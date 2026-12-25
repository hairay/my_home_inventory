import 'package:drift/drift.dart';

/// 批次欄位的部分更新（patch）：每個欄位以 Drift [Value] 表達
/// 「設定為某值（含 null）」或「不變更（[Value.absent]）」。
///
/// 供物品詳情頁的批次編輯表單使用：只把「已修改」的欄位放進 patch，
/// repository 於單一交易內只更新 present 的欄位，並寫入 `UPDATE` log
/// （note 說明變更的欄位名稱）。清空到期日／價格／購買日期＝送出
/// `Value(null)`。
///
/// 空白 patch（[isEmpty]）沿用 `ItemPatch`／`updateItem` 的契約：仍
/// bump `updated_at` 並寫一筆 UPDATE log（note 為空字串）——稽核軌跡
/// 記錄每次儲存嘗試。
final class LotPatch {
  /// 建立批次 patch；每個欄位預設 absent（不變更）。
  const LotPatch({
    this.expiryDate = const Value.absent(),
    this.expiryNeedsConfirm = const Value.absent(),
    this.price = const Value.absent(),
    this.purchaseDate = const Value.absent(),
  });

  /// 到期日（可清空為 null；以 `formatIsoDate` 儲存 `'YYYY-MM-DD'`）。
  final Value<DateTime?> expiryDate;

  /// 「到期日待確認」旗標（OCR 結果一律為 true，經使用者確認後歸 false）。
  final Value<bool> expiryNeedsConfirm;

  /// 單價（可清空為 null；present 且非 null 時須 ≥ 0 且有限）。
  final Value<double?> price;

  /// 購買日期（可清空為 null；以 `formatIsoDate` 儲存）。
  final Value<DateTime?> purchaseDate;

  /// 所有欄位皆 absent（沒有任何欄位要更新）。
  bool get isEmpty =>
      !expiryDate.present &&
      !expiryNeedsConfirm.present &&
      !price.present &&
      !purchaseDate.present;
}

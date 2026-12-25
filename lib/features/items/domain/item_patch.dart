import 'package:drift/drift.dart';

/// 物品欄位的部分更新（patch）：每個欄位以 Drift [Value] 表達
/// 「設定為某值（含 null，[Value] 有值）」或「不變更（[Value.absent]）」。
///
/// 與 `updateItem` 的「null = 不變更」簽名不同，本類別可以把非必填欄位
/// **清空為 null**（送出 `Value(null)`），同時不誤觸其他欄位。
///
/// 動態欄位顯示開關（PRD §4、TC-UI-01）：編輯表單只把「可見且已修改」
/// 的欄位放進 patch；隱藏欄位一律 absent——**隱藏欄位不刪除已存值**。
/// repository 只更新 present 的欄位，並在單一交易內 bump `updated_at`、
/// 寫入 `UPDATE` log 與刷新 FTS。
final class ItemPatch {
  /// 建立物品 patch；每個欄位預設 absent（不變更）。
  const ItemPatch({
    this.name = const Value.absent(),
    this.notes = const Value.absent(),
    this.barcode = const Value.absent(),
    this.unit = const Value.absent(),
    this.url = const Value.absent(),
    this.loanedTo = const Value.absent(),
    this.minQuantity = const Value.absent(),
    this.remindDaysBefore = const Value.absent(),
    this.warrantyDate = const Value.absent(),
    this.loanedDate = const Value.absent(),
  });

  /// 名稱（必填欄位；present 時不得為空白，trim 後儲存）。
  final Value<String> name;

  /// 備註（可清空為 null）。
  final Value<String?> notes;

  /// 條碼（可清空為 null）。
  final Value<String?> barcode;

  /// 單位（可清空為 null）。
  final Value<String?> unit;

  /// 網址（可清空為 null；不驗證格式）。
  final Value<String?> url;

  /// 借出對象（可清空為 null）。
  final Value<String?> loanedTo;

  /// 低庫存門檻（可清空為 null；present 且非 null 時須 ≥ 0 且有限）。
  final Value<double?> minQuantity;

  /// 提前提醒天數（可清空為 null；present 且非 null 時限 1–30）。
  final Value<int?> remindDaysBefore;

  /// 保固期（可清空為 null；以 `formatIsoDate` 儲存 `'YYYY-MM-DD'`）。
  final Value<DateTime?> warrantyDate;

  /// 借出日期（可清空為 null；以 `formatIsoDate` 儲存）。
  final Value<DateTime?> loanedDate;

  /// 所有欄位皆 absent（沒有任何欄位要更新）。
  ///
  /// 呼叫端以此略過無意義的寫入；repository 端若仍收到空 patch，沿用
  /// `updateItem` 的契約：仍 bump `updated_at` 並寫一筆 `UPDATE` log。
  bool get isEmpty =>
      !name.present &&
      !notes.present &&
      !barcode.present &&
      !unit.present &&
      !url.present &&
      !loanedTo.present &&
      !minQuantity.present &&
      !remindDaysBefore.present &&
      !warrantyDate.present &&
      !loanedDate.present;
}

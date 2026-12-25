/// 物品詳情／列表可動態開關顯示的欄位（PRD v1.3 §3.6：動態欄位開關，
/// 隱藏欄位不刪除已存值）。
enum FieldKey {
  warrantyDate,
  price,
  purchaseDate,
  url,
  loanedTo,
  notes,
  barcode,
  minQuantity,
  remindDaysBefore,
  tags,
}

/// 使用者偏好的欄位顯示狀態（純領域模型）。
///
/// 預設所有欄位皆顯示；序列化時未知 key 或型別錯誤的值一律回退預設
/// （顯示），不拋例外。
class FieldVisibility {
  /// 建立欄位顯示偏好；每個欄位預設顯示。
  const FieldVisibility({
    this.warrantyDate = true,
    this.price = true,
    this.purchaseDate = true,
    this.url = true,
    this.loanedTo = true,
    this.notes = true,
    this.barcode = true,
    this.minQuantity = true,
    this.remindDaysBefore = true,
    this.tags = true,
  });

  /// 所有欄位皆顯示的預設偏好。
  const FieldVisibility.allVisible() : this();

  /// 還原序列化時的預設值（全顯示）。
  static const FieldVisibility fallback = FieldVisibility.allVisible();

  final bool warrantyDate;
  final bool price;
  final bool purchaseDate;
  final bool url;
  final bool loanedTo;
  final bool notes;
  final bool barcode;
  final bool minQuantity;
  final bool remindDaysBefore;
  final bool tags;

  /// 查詢單一欄位目前是否顯示。
  bool visible(FieldKey key) {
    return switch (key) {
      FieldKey.warrantyDate => warrantyDate,
      FieldKey.price => price,
      FieldKey.purchaseDate => purchaseDate,
      FieldKey.url => url,
      FieldKey.loanedTo => loanedTo,
      FieldKey.notes => notes,
      FieldKey.barcode => barcode,
      FieldKey.minQuantity => minQuantity,
      FieldKey.remindDaysBefore => remindDaysBefore,
      FieldKey.tags => tags,
    };
  }

  /// 回傳將 [key] 設為 [isVisible] 後的新偏好（原物件不變）。
  FieldVisibility withField(FieldKey key, bool isVisible) {
    return switch (key) {
      FieldKey.warrantyDate => copyWith(warrantyDate: isVisible),
      FieldKey.price => copyWith(price: isVisible),
      FieldKey.purchaseDate => copyWith(purchaseDate: isVisible),
      FieldKey.url => copyWith(url: isVisible),
      FieldKey.loanedTo => copyWith(loanedTo: isVisible),
      FieldKey.notes => copyWith(notes: isVisible),
      FieldKey.barcode => copyWith(barcode: isVisible),
      FieldKey.minQuantity => copyWith(minQuantity: isVisible),
      FieldKey.remindDaysBefore => copyWith(remindDaysBefore: isVisible),
      FieldKey.tags => copyWith(tags: isVisible),
    };
  }

  FieldVisibility copyWith({
    bool? warrantyDate,
    bool? price,
    bool? purchaseDate,
    bool? url,
    bool? loanedTo,
    bool? notes,
    bool? barcode,
    bool? minQuantity,
    bool? remindDaysBefore,
    bool? tags,
  }) {
    return FieldVisibility(
      warrantyDate: warrantyDate ?? this.warrantyDate,
      price: price ?? this.price,
      purchaseDate: purchaseDate ?? this.purchaseDate,
      url: url ?? this.url,
      loanedTo: loanedTo ?? this.loanedTo,
      notes: notes ?? this.notes,
      barcode: barcode ?? this.barcode,
      minQuantity: minQuantity ?? this.minQuantity,
      remindDaysBefore: remindDaysBefore ?? this.remindDaysBefore,
      tags: tags ?? this.tags,
    );
  }

  Map<String, Object> toJson() {
    return <String, Object>{
      for (final FieldKey key in FieldKey.values) key.name: visible(key),
    };
  }

  /// 由 JSON 還原；缺失、未知 key 或型別錯誤的值一律回退預設（顯示）。
  factory FieldVisibility.fromJson(Map<String, Object?> json) {
    bool visibleOf(FieldKey key) {
      final Object? value = json[key.name];
      return value is bool ? value : true;
    }

    return FieldVisibility(
      warrantyDate: visibleOf(FieldKey.warrantyDate),
      price: visibleOf(FieldKey.price),
      purchaseDate: visibleOf(FieldKey.purchaseDate),
      url: visibleOf(FieldKey.url),
      loanedTo: visibleOf(FieldKey.loanedTo),
      notes: visibleOf(FieldKey.notes),
      barcode: visibleOf(FieldKey.barcode),
      minQuantity: visibleOf(FieldKey.minQuantity),
      remindDaysBefore: visibleOf(FieldKey.remindDaysBefore),
      tags: visibleOf(FieldKey.tags),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is FieldVisibility &&
        other.warrantyDate == warrantyDate &&
        other.price == price &&
        other.purchaseDate == purchaseDate &&
        other.url == url &&
        other.loanedTo == loanedTo &&
        other.notes == notes &&
        other.barcode == barcode &&
        other.minQuantity == minQuantity &&
        other.remindDaysBefore == remindDaysBefore &&
        other.tags == tags;
  }

  @override
  int get hashCode => Object.hash(
    warrantyDate,
    price,
    purchaseDate,
    url,
    loanedTo,
    notes,
    barcode,
    minQuantity,
    remindDaysBefore,
    tags,
  );

  @override
  String toString() =>
      'FieldVisibility(${toJson().entries.map((e) => '${e.key}: ${e.value}').join(', ')})';
}

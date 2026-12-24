import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';

/// Domain enums whose uppercase string values are stored in DB columns.
///
/// The uppercase values must match the CHECK constraints of the verified DDL
/// in `schema_sql.dart`. Drift columns intentionally use plain `text()` here
/// instead of `textEnum<...>()`, because `textEnum` would store the lowercase
/// Dart enum names, which the CHECK constraints reject.
///
/// `OcrConfidence` itself lives in `capability_interfaces.dart` and is reused
/// via the [OcrConfidenceStorage] extension below.

/// `nodes.node_type` CHECK list: 'SPACE' | 'CONTAINER'.
enum NodeType { space, container }

/// `nodes.template_type` CHECK list (8 space templates).
enum TemplateType {
  fridge,
  pantry,
  bookshelf,
  closet,
  meds,
  movingBox,
  collection,
  custom,
}

/// `media.media_type` CHECK list: 'IMAGE' | 'PDF_ATTACHMENT'.
enum MediaType { image, pdfAttachment }

/// `identifiers.target_type` CHECK list: 'NODE' | 'ITEM'.
enum IdentifierTargetType { node, item }

/// `identifiers.kind` CHECK list: 'QR' | 'NFC_UID'.
enum IdentifierKind { qr, nfcUid }

/// `barcode_cache.source` CHECK list (4 lookup origins).
enum BarcodeSource { user, openFoodFacts, openLibrary, googleBooks }

/// `inventory_logs.action_type` CHECK list (9 audit actions).
enum InventoryActionType {
  create,
  update,
  move,
  consume,
  restock,
  adjust,
  merge,
  softDelete,
  restore,
}

/// Storage mapping for `nodes.node_type`.
extension NodeTypeStorage on NodeType {
  /// Value stored in the `node_type` column.
  String get storageValue => switch (this) {
    NodeType.space => 'SPACE',
    NodeType.container => 'CONTAINER',
  };

  /// Resolves a `node_type` column value; throws [ArgumentError] when
  /// [value] is outside the CHECK list.
  static NodeType fromStorage(String value) => NodeType.values.firstWhere(
    (type) => type.storageValue == value,
    orElse: () =>
        throw ArgumentError.value(value, 'value', 'Unknown node_type'),
  );
}

/// Storage mapping for `nodes.template_type`.
extension TemplateTypeStorage on TemplateType {
  /// Value stored in the `template_type` column.
  String get storageValue => switch (this) {
    TemplateType.fridge => 'FRIDGE',
    TemplateType.pantry => 'PANTRY',
    TemplateType.bookshelf => 'BOOKSHELF',
    TemplateType.closet => 'CLOSET',
    TemplateType.meds => 'MEDS',
    TemplateType.movingBox => 'MOVING_BOX',
    TemplateType.collection => 'COLLECTION',
    TemplateType.custom => 'CUSTOM',
  };

  /// Resolves a `template_type` column value; throws [ArgumentError] when
  /// [value] is outside the CHECK list.
  static TemplateType fromStorage(String value) =>
      TemplateType.values.firstWhere(
        (type) => type.storageValue == value,
        orElse: () =>
            throw ArgumentError.value(value, 'value', 'Unknown template_type'),
      );
}

/// Storage mapping for `media.media_type`.
extension MediaTypeStorage on MediaType {
  /// Value stored in the `media_type` column.
  String get storageValue => switch (this) {
    MediaType.image => 'IMAGE',
    MediaType.pdfAttachment => 'PDF_ATTACHMENT',
  };

  /// Resolves a `media_type` column value; throws [ArgumentError] when
  /// [value] is outside the CHECK list.
  static MediaType fromStorage(String value) => MediaType.values.firstWhere(
    (type) => type.storageValue == value,
    orElse: () =>
        throw ArgumentError.value(value, 'value', 'Unknown media_type'),
  );
}

/// Storage mapping for `identifiers.target_type`.
extension IdentifierTargetTypeStorage on IdentifierTargetType {
  /// Value stored in the `target_type` column.
  String get storageValue => switch (this) {
    IdentifierTargetType.node => 'NODE',
    IdentifierTargetType.item => 'ITEM',
  };

  /// Resolves a `target_type` column value; throws [ArgumentError] when
  /// [value] is outside the CHECK list.
  static IdentifierTargetType fromStorage(String value) =>
      IdentifierTargetType.values.firstWhere(
        (type) => type.storageValue == value,
        orElse: () =>
            throw ArgumentError.value(value, 'value', 'Unknown target_type'),
      );
}

/// Storage mapping for `identifiers.kind`.
extension IdentifierKindStorage on IdentifierKind {
  /// Value stored in the `kind` column.
  String get storageValue => switch (this) {
    IdentifierKind.qr => 'QR',
    IdentifierKind.nfcUid => 'NFC_UID',
  };

  /// Resolves a `kind` column value; throws [ArgumentError] when [value] is
  /// outside the CHECK list.
  static IdentifierKind fromStorage(String value) =>
      IdentifierKind.values.firstWhere(
        (kind) => kind.storageValue == value,
        orElse: () => throw ArgumentError.value(
          value,
          'value',
          'Unknown identifier kind',
        ),
      );
}

/// Storage mapping for `barcode_cache.source`.
extension BarcodeSourceStorage on BarcodeSource {
  /// Value stored in the `source` column.
  String get storageValue => switch (this) {
    BarcodeSource.user => 'USER',
    BarcodeSource.openFoodFacts => 'OPEN_FOOD_FACTS',
    BarcodeSource.openLibrary => 'OPEN_LIBRARY',
    BarcodeSource.googleBooks => 'GOOGLE_BOOKS',
  };

  /// Resolves a `source` column value; throws [ArgumentError] when [value] is
  /// outside the CHECK list.
  static BarcodeSource fromStorage(String value) =>
      BarcodeSource.values.firstWhere(
        (source) => source.storageValue == value,
        orElse: () =>
            throw ArgumentError.value(value, 'value', 'Unknown barcode source'),
      );
}

/// Storage mapping for `inventory_logs.action_type`.
extension InventoryActionTypeStorage on InventoryActionType {
  /// Value stored in the `action_type` column.
  String get storageValue => switch (this) {
    InventoryActionType.create => 'CREATE',
    InventoryActionType.update => 'UPDATE',
    InventoryActionType.move => 'MOVE',
    InventoryActionType.consume => 'CONSUME',
    InventoryActionType.restock => 'RESTOCK',
    InventoryActionType.adjust => 'ADJUST',
    InventoryActionType.merge => 'MERGE',
    InventoryActionType.softDelete => 'SOFT_DELETE',
    InventoryActionType.restore => 'RESTORE',
  };

  /// Resolves an `action_type` column value; throws [ArgumentError] when
  /// [value] is outside the CHECK list.
  static InventoryActionType fromStorage(String value) =>
      InventoryActionType.values.firstWhere(
        (action) => action.storageValue == value,
        orElse: () =>
            throw ArgumentError.value(value, 'value', 'Unknown action_type'),
      );
}

/// Storage mapping for the existing [OcrConfidence] capability enum, stored
/// in `item_lots.ocr_confidence`.
extension OcrConfidenceStorage on OcrConfidence {
  /// Value stored in the `ocr_confidence` column.
  String get storageValue => switch (this) {
    OcrConfidence.high => 'HIGH',
    OcrConfidence.medium => 'MEDIUM',
    OcrConfidence.low => 'LOW',
  };

  /// Resolves an `ocr_confidence` column value; throws [ArgumentError] when
  /// [value] is outside the CHECK list.
  static OcrConfidence fromStorage(String value) =>
      OcrConfidence.values.firstWhere(
        (confidence) => confidence.storageValue == value,
        orElse: () =>
            throw ArgumentError.value(value, 'value', 'Unknown ocr_confidence'),
      );
}

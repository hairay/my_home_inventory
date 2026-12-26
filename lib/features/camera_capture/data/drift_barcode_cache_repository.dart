import 'package:drift/drift.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/utils/clock.dart';

import '../domain/barcode_cache_repository.dart';

/// Drift-backed [BarcodeCacheRepository].
///
/// Offline-first personal barcode cache where `source = 'USER'` always wins
/// over external lookups (TC-BAR-01).
final class DriftBarcodeCacheRepository implements BarcodeCacheRepository {
  DriftBarcodeCacheRepository(this._db, {Clock? clock})
    : _clock = clock ?? const SystemClock();

  final AppDatabase _db;
  final Clock _clock;

  @override
  Future<BarcodeCacheData?> getByBarcode(String barcode) async {
    final trimmed = barcode.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    return (_db.select(_db.barcodeCache)
          ..where((tbl) => tbl.barcode.equals(trimmed))
          ..where((tbl) => tbl.deletedAt.isNull()))
        .getSingleOrNull();
  }

  @override
  Future<BarcodeCacheData> saveUserOverride({
    required String barcode,
    required String productName,
    String? brand,
    String? defaultCategory,
  }) async {
    final trimmedBarcode = _requireNonEmpty(barcode, 'barcode', '條碼不得為空白');
    final trimmedName = _requireNonEmpty(
      productName,
      'productName',
      '商品名稱不得為空白',
    );
    final now = _clock.now().millisecondsSinceEpoch;
    return _db.transaction(() async {
      await _db
          .into(_db.barcodeCache)
          .insertOnConflictUpdate(
            BarcodeCacheCompanion.insert(
              barcode: trimmedBarcode,
              productName: trimmedName,
              brand: Value(_normalizeOptional(brand)),
              defaultCategory: Value(_normalizeOptional(defaultCategory)),
              source: BarcodeSource.user.storageValue,
              updatedAt: now,
              deletedAt: const Value(null),
            ),
          );
      return (_db.select(
        _db.barcodeCache,
      )..where((tbl) => tbl.barcode.equals(trimmedBarcode))).getSingle();
    });
  }

  @override
  Future<bool> saveExternal({
    required String barcode,
    required String productName,
    required BarcodeSource source,
    String? brand,
    String? defaultCategory,
  }) async {
    if (source == BarcodeSource.user) {
      throw ArgumentError.value(
        source,
        'source',
        '外部快取寫入不得使用 BarcodeSource.user，請改用 saveUserOverride',
      );
    }
    final trimmedBarcode = _requireNonEmpty(barcode, 'barcode', '條碼不得為空白');
    final trimmedName = _requireNonEmpty(
      productName,
      'productName',
      '商品名稱不得為空白',
    );
    final now = _clock.now().millisecondsSinceEpoch;
    return _db.transaction(() async {
      final existing = await (_db.select(
        _db.barcodeCache,
      )..where((tbl) => tbl.barcode.equals(trimmedBarcode))).getSingleOrNull();
      // TC-BAR-01: active USER override must never be overwritten by external.
      if (existing != null &&
          existing.deletedAt == null &&
          existing.source == BarcodeSource.user.storageValue) {
        return false;
      }
      await _db
          .into(_db.barcodeCache)
          .insertOnConflictUpdate(
            BarcodeCacheCompanion.insert(
              barcode: trimmedBarcode,
              productName: trimmedName,
              brand: Value(_normalizeOptional(brand)),
              defaultCategory: Value(_normalizeOptional(defaultCategory)),
              source: source.storageValue,
              updatedAt: now,
              deletedAt: const Value(null),
            ),
          );
      return true;
    });
  }

  String _requireNonEmpty(String value, String name, String message) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(value, name, message);
    }
    return trimmed;
  }

  String? _normalizeOptional(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

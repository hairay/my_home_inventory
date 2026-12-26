import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';

/// Repository contract for the offline-first `barcode_cache` table.
///
/// Rule (PRD v1.3 US-02 / TC-BAR-01): user-entered entries (`source = 'USER'`)
/// always outrank external databases and must never be overwritten by an
/// external lookup.
abstract class BarcodeCacheRepository {
  /// Returns the active cache entry for [barcode] (trimmed), or `null` when
  /// missing or soft-deleted.
  Future<BarcodeCacheData?> getByBarcode(String barcode);

  /// Saves (or overwrites) a user-entered barcode mapping with
  /// `source = 'USER'`. Clears `deleted_at` when reviving a soft-deleted row.
  Future<BarcodeCacheData> saveUserOverride({
    required String barcode,
    required String productName,
    String? brand,
    String? defaultCategory,
  });

  /// Saves an external lookup result into `barcode_cache`.
  ///
  /// Throws [ArgumentError] if [source] is [BarcodeSource.user].
  /// Returns `false` (leaving the existing row untouched) when an active
  /// `source = 'USER'` entry already exists for [barcode].
  Future<bool> saveExternal({
    required String barcode,
    required String productName,
    required BarcodeSource source,
    String? brand,
    String? defaultCategory,
  });
}

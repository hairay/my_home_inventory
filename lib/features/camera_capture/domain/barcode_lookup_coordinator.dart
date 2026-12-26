import 'package:flutter/foundation.dart';

import 'package:my_home_inventory/core/database/tables/enums.dart';

import 'barcode_cache_repository.dart';
import 'barcode_lookup_service.dart';
import 'barcode_lookup_state.dart';

/// Offline-first barcode lookup state machine (PRD v1.3 US-02 / TC-BAR-01).
///
/// Order of resolution:
/// 1. Local `barcode_cache` (active row only). Any hit — especially
///    `source = 'USER'` — returns [BarcodeLookupCacheHit] immediately without
///    calling the external network service.
/// 2. External [BarcodeLookupService]. A hit is saved via
///    [BarcodeCacheRepository.saveExternal] (which still protects any active
///    `USER` override) and returns [BarcodeLookupExternalHit].
/// 3. External `null` returns [BarcodeLookupMiss].
/// 4. External exception is reported via [FlutterError.reportError] and
///    returns [BarcodeLookupOfflineMiss] so the user can name the item offline.
final class BarcodeLookupCoordinator {
  const BarcodeLookupCoordinator({
    required this.cacheRepository,
    required this.lookupService,
  });

  final BarcodeCacheRepository cacheRepository;
  final BarcodeLookupService lookupService;

  Future<BarcodeLookupState> lookup(String rawBarcode) async {
    final barcode = rawBarcode.trim();
    if (barcode.isEmpty) {
      return const BarcodeLookupIdle();
    }

    final cached = await cacheRepository.getByBarcode(barcode);
    if (cached != null) {
      return BarcodeLookupCacheHit(
        BarcodeLookupResult(
          barcode: cached.barcode,
          productName: cached.productName,
          brand: cached.brand,
          defaultCategory: cached.defaultCategory,
          source: BarcodeSourceStorage.fromStorage(cached.source),
          fromCache: true,
        ),
      );
    }

    final BarcodeLookupResult? remote;
    try {
      remote = await lookupService.lookup(barcode);
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'barcode_lookup',
          context: ErrorDescription('外部條碼查詢失敗，轉為離線未命中狀態'),
        ),
      );
      return BarcodeLookupOfflineMiss(barcode, reason: error.toString());
    }

    if (remote == null) {
      return BarcodeLookupMiss(barcode);
    }

    final normalized = BarcodeLookupResult(
      barcode: barcode,
      productName: remote.productName.trim(),
      brand: remote.brand,
      defaultCategory: remote.defaultCategory,
      source: remote.source == BarcodeSource.user
          ? BarcodeSource.openFoodFacts
          : remote.source,
      fromCache: false,
    );
    await cacheRepository.saveExternal(
      barcode: normalized.barcode,
      productName: normalized.productName,
      brand: normalized.brand,
      defaultCategory: normalized.defaultCategory,
      source: normalized.source,
    );
    return BarcodeLookupExternalHit(normalized);
  }

  /// Persists a user-entered barcode mapping with `source = 'USER'`.
  Future<void> saveUserMapping({
    required String barcode,
    required String productName,
    String? brand,
    String? defaultCategory,
  }) async {
    await cacheRepository.saveUserOverride(
      barcode: barcode,
      productName: productName,
      brand: brand,
      defaultCategory: defaultCategory,
    );
  }
}

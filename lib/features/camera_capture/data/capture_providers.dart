import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/providers/app_providers.dart';

import '../domain/barcode_cache_repository.dart';
import '../domain/barcode_lookup_coordinator.dart';
import '../domain/barcode_lookup_service.dart';
import 'drift_barcode_cache_repository.dart';

/// Local `barcode_cache` repository provider.
final barcodeCacheRepositoryProvider = Provider<BarcodeCacheRepository>((ref) {
  return DriftBarcodeCacheRepository(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  );
});

/// External barcode lookup service provider.
///
/// Defaults to [OfflineBarcodeLookupService] until a remote HTTP client is
/// attached; tests override this provider to verify cache/external precedence.
final barcodeLookupServiceProvider = Provider<BarcodeLookupService>((ref) {
  return const OfflineBarcodeLookupService();
});

/// Coordinator driving the offline-first barcode lookup state machine.
final barcodeLookupCoordinatorProvider = Provider<BarcodeLookupCoordinator>((
  ref,
) {
  return BarcodeLookupCoordinator(
    cacheRepository: ref.watch(barcodeCacheRepositoryProvider),
    lookupService: ref.watch(barcodeLookupServiceProvider),
  );
});

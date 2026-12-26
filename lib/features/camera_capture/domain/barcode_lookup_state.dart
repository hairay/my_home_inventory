import 'package:my_home_inventory/core/database/tables/enums.dart';

/// Resolved barcode product metadata returned by either the local
/// `barcode_cache` or an external lookup provider.
final class BarcodeLookupResult {
  const BarcodeLookupResult({
    required this.barcode,
    required this.productName,
    required this.source,
    required this.fromCache,
    this.brand,
    this.defaultCategory,
  });

  final String barcode;
  final String productName;
  final String? brand;
  final String? defaultCategory;
  final BarcodeSource source;

  /// `true` when loaded from local `barcode_cache` without hitting network.
  final bool fromCache;
}

/// Finite state machine for barcode lookup on the capture confirmation screen.
sealed class BarcodeLookupState {
  const BarcodeLookupState();
}

final class BarcodeLookupIdle extends BarcodeLookupState {
  const BarcodeLookupIdle();
}

final class BarcodeLookupLoading extends BarcodeLookupState {
  const BarcodeLookupLoading(this.barcode);

  final String barcode;
}

/// Local cache hit (`USER` override or previously fetched external record).
final class BarcodeLookupCacheHit extends BarcodeLookupState {
  const BarcodeLookupCacheHit(this.result);

  final BarcodeLookupResult result;
}

/// External lookup hit (written back to `barcode_cache` unless a `USER`
/// override already exists).
final class BarcodeLookupExternalHit extends BarcodeLookupState {
  const BarcodeLookupExternalHit(this.result);

  final BarcodeLookupResult result;
}

/// Neither local cache nor external source knows this barcode; prompt the user
/// to enter a name manually so future scans hit local cache offline.
final class BarcodeLookupMiss extends BarcodeLookupState {
  const BarcodeLookupMiss(this.barcode);

  final String barcode;
}

/// External lookup failed (e.g. offline/timeout) and no cache entry existed.
final class BarcodeLookupOfflineMiss extends BarcodeLookupState {
  const BarcodeLookupOfflineMiss(this.barcode, {this.reason});

  final String barcode;
  final String? reason;
}

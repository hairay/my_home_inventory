import 'barcode_lookup_state.dart';

/// Abstraction for external barcode metadata lookup (e.g. Open Food Facts,
/// Open Library, Google Books). Kept injectable so tests never touch the
/// network and future HTTP clients plug in without modifying the state machine.
abstract class BarcodeLookupService {
  /// Looks up [barcode] externally. Returns `null` when not found; throws on
  /// transport/service failure so the state machine distinguishes miss vs.
  /// offline/failure.
  Future<BarcodeLookupResult?> lookup(String barcode);
}

/// Default offline-first lookup service used when no remote HTTP client is
/// configured yet.
final class OfflineBarcodeLookupService implements BarcodeLookupService {
  const OfflineBarcodeLookupService();

  @override
  Future<BarcodeLookupResult?> lookup(String barcode) async => null;
}

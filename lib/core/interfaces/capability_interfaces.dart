enum OcrConfidence { high, medium, low }

class ParsedExpiryResult {
  final DateTime? expiryDate;
  final OcrConfidence confidence;
  final bool needsConfirm;
  final String? matchedKeyword;

  const ParsedExpiryResult({
    this.expiryDate,
    required this.confidence,
    this.needsConfirm = true,
    this.matchedKeyword,
  });
}

abstract class OcrService {
  Future<String> extractText(String imagePath);
  ParsedExpiryResult parseExpiry(String rawText);
}

abstract class BarcodeService {
  Future<List<String>> scanFromImage(String imagePath);
}

abstract class BackgroundRemovalService {
  bool get isSupported;

  /// Returns null on failure so the caller gracefully falls back to the original image.
  Future<String?> removeBackground(String imagePath);
}

abstract class NfcService {
  Future<bool> isAvailable();
  Future<String?> readTagUid();
  Future<void> writeDeepLink(String uri);
}

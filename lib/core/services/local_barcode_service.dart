import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';

/// Callback used to scan barcode/QR payloads from an image file path.
typedef ImageBarcodeScanner = Future<List<String>> Function(String imagePath);

/// Default [BarcodeService] implementation.
///
/// Injects the platform barcode scanner via [scanner] so business logic stays
/// decoupled from native SDKs (ML Kit / ZXing / desktop scanners).
final class LocalBarcodeService implements BarcodeService {
  const LocalBarcodeService({this.scanner});

  final ImageBarcodeScanner? scanner;

  @override
  Future<List<String>> scanFromImage(String imagePath) async {
    final trimmed = imagePath.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(imagePath, 'imagePath', '影像路徑不得為空白');
    }
    final activeScanner = scanner;
    if (activeScanner == null) {
      throw UnsupportedError('目前平台尚未注入條碼辨識引擎，請手動輸入條碼');
    }
    final rawCodes = await activeScanner(trimmed);
    final seen = <String>{};
    final cleaned = <String>[];
    for (final code in rawCodes) {
      final value = code.trim();
      if (value.isNotEmpty && seen.add(value)) {
        cleaned.add(value);
      }
    }
    return cleaned;
  }
}

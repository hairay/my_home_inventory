import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';
import 'package:my_home_inventory/core/utils/date_ocr_parser.dart';

/// Callback used to extract raw text from an image file path.
typedef TextExtractor = Future<String> Function(String imagePath);

/// Default [OcrService] implementation.
///
/// Delegates expiry date parsing to [DateOcrParser] and injects the platform
/// OCR engine via [textExtractor] so core/UI remain decoupled from native
/// SDKs (ML Kit / Apple Vision / Windows OCR) and remain fully unit-testable.
final class LocalOcrService implements OcrService {
  const LocalOcrService({this.textExtractor});

  final TextExtractor? textExtractor;

  @override
  Future<String> extractText(String imagePath) async {
    final trimmed = imagePath.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(imagePath, 'imagePath', '影像路徑不得為空白');
    }
    final extractor = textExtractor;
    if (extractor == null) {
      throw UnsupportedError('目前平台尚未注入裝置端 OCR 引擎，請改用文字解析或手動輸入');
    }
    return extractor(trimmed);
  }

  @override
  ParsedExpiryResult parseExpiry(String rawText) {
    return DateOcrParser.parse(rawText);
  }
}

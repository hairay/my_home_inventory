import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

/// Extracts text from [imagePath] on-device using Google ML Kit Chinese OCR.
///
/// Always closes the native [TextRecognizer] instance in `finally` to avoid
/// leaking native memory.
Future<String> extractTextWithMlKit(String imagePath) async {
  final InputImage inputImage = InputImage.fromFilePath(imagePath);
  final TextRecognizer recognizer = TextRecognizer(
    script: TextRecognitionScript.chinese,
  );
  try {
    final RecognizedText result = await recognizer.processImage(inputImage);
    return result.text;
  } finally {
    await recognizer.close();
  }
}

/// Scans all supported barcode/QR formats from [imagePath] on-device using
/// Google ML Kit.
///
/// Always closes the native [BarcodeScanner] instance in `finally` to avoid
/// leaking native memory.
Future<List<String>> scanBarcodesWithMlKit(String imagePath) async {
  final InputImage inputImage = InputImage.fromFilePath(imagePath);
  final BarcodeScanner scanner = BarcodeScanner(
    formats: const <BarcodeFormat>[BarcodeFormat.all],
  );
  try {
    final List<Barcode> barcodes = await scanner.processImage(inputImage);
    return barcodes.map((Barcode b) => b.rawValue).whereType<String>().toList();
  } finally {
    await scanner.close();
  }
}

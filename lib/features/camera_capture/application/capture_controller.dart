import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/items/data/item_repository_providers.dart';
import 'package:my_home_inventory/features/items/domain/lot_draft.dart';

import '../data/capture_providers.dart';
import '../domain/barcode_lookup_state.dart';

/// Immutable draft state for the single-shot capture & manual confirmation page.
final class CaptureDraftState {
  const CaptureDraftState({
    this.imagePath,
    this.rawOcrText = '',
    this.parsedExpiry,
    this.barcode = '',
    this.barcodeLookupState = const BarcodeLookupIdle(),
    this.existingItems = const <Item>[],
    this.productName = '',
    this.expiryDate,
    this.expiryConfirmed = false,
    this.analyzing = false,
    this.saving = false,
    this.errorMessage,
  });

  final String? imagePath;
  final String rawOcrText;
  final ParsedExpiryResult? parsedExpiry;
  final String barcode;
  final BarcodeLookupState barcodeLookupState;
  final List<Item> existingItems;
  final String productName;
  final DateTime? expiryDate;
  final bool expiryConfirmed;
  final bool analyzing;
  final bool saving;
  final String? errorMessage;

  static const Object _sentinel = Object();

  CaptureDraftState copyWith({
    Object? imagePath = _sentinel,
    String? rawOcrText,
    Object? parsedExpiry = _sentinel,
    String? barcode,
    BarcodeLookupState? barcodeLookupState,
    List<Item>? existingItems,
    String? productName,
    Object? expiryDate = _sentinel,
    bool? expiryConfirmed,
    bool? analyzing,
    bool? saving,
    Object? errorMessage = _sentinel,
  }) {
    return CaptureDraftState(
      imagePath: identical(imagePath, _sentinel)
          ? this.imagePath
          : imagePath as String?,
      rawOcrText: rawOcrText ?? this.rawOcrText,
      parsedExpiry: identical(parsedExpiry, _sentinel)
          ? this.parsedExpiry
          : parsedExpiry as ParsedExpiryResult?,
      barcode: barcode ?? this.barcode,
      barcodeLookupState: barcodeLookupState ?? this.barcodeLookupState,
      existingItems: existingItems ?? this.existingItems,
      productName: productName ?? this.productName,
      expiryDate: identical(expiryDate, _sentinel)
          ? this.expiryDate
          : expiryDate as DateTime?,
      expiryConfirmed: expiryConfirmed ?? this.expiryConfirmed,
      analyzing: analyzing ?? this.analyzing,
      saving: saving ?? this.saving,
      errorMessage: identical(errorMessage, _sentinel)
          ? this.errorMessage
          : errorMessage as String?,
    );
  }
}

/// Controller driving the single-shot capture & confirmation flow (PRD §6.1–6.2).
final captureControllerProvider =
    NotifierProvider.autoDispose<CaptureController, CaptureDraftState>(
      CaptureController.new,
    );

final class CaptureController extends Notifier<CaptureDraftState> {
  @override
  CaptureDraftState build() => const CaptureDraftState();

  /// Runs [OcrService] and [BarcodeService] on [imagePath] and updates the
  /// draft state for manual confirmation.
  Future<void> analyzeImage(String imagePath) async {
    final trimmed = imagePath.trim();
    if (trimmed.isEmpty) {
      state = state.copyWith(errorMessage: '請先輸入或選擇影像路徑');
      return;
    }

    state = state.copyWith(
      imagePath: trimmed,
      analyzing: true,
      errorMessage: null,
    );

    String rawText = state.rawOcrText;
    ParsedExpiryResult? parsed = state.parsedExpiry;
    final errors = <String>[];

    try {
      final ocr = ref.read(ocrServiceProvider);
      rawText = await ocr.extractText(trimmed);
      parsed = ocr.parseExpiry(rawText);
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'capture_ocr',
          context: ErrorDescription('影像 OCR 辨識失敗'),
        ),
      );
      errors.add(
        error is UnsupportedError ? (error.message ?? 'OCR 尚未支援') : 'OCR 辨識失敗',
      );
    }

    String scannedBarcode = state.barcode;
    try {
      final codes = await ref
          .read(barcodeServiceProvider)
          .scanFromImage(trimmed);
      if (codes.isNotEmpty) {
        scannedBarcode = codes.first;
      }
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'capture_barcode',
          context: ErrorDescription('影像條碼掃描失敗'),
        ),
      );
      errors.add(
        error is UnsupportedError ? (error.message ?? '條碼掃描尚未支援') : '條碼掃描失敗',
      );
    }

    state = state.copyWith(
      rawOcrText: rawText,
      parsedExpiry: parsed,
      expiryDate: parsed?.expiryDate ?? state.expiryDate,
      expiryConfirmed: false,
      barcode: scannedBarcode,
      analyzing: false,
      errorMessage: errors.isEmpty ? null : errors.join('；'),
    );

    if (scannedBarcode.isNotEmpty) {
      await lookupBarcode(scannedBarcode);
    }
  }

  /// Parses [rawText] with [OcrService.parseExpiry] and resets explicit
  /// expiry confirmation so every OCR result starts as `needsConfirm = true`.
  void parseOcrText(String rawText) {
    final parsed = ref.read(ocrServiceProvider).parseExpiry(rawText);
    state = state.copyWith(
      rawOcrText: rawText,
      parsedExpiry: parsed,
      expiryDate: parsed.expiryDate,
      expiryConfirmed: false,
      errorMessage: null,
    );
  }

  /// Looks up [rawBarcode] via the offline-first [BarcodeLookupCoordinator]
  /// and queries active items sharing the barcode (TC-BAR-03).
  Future<void> lookupBarcode(String rawBarcode) async {
    final barcode = rawBarcode.trim();
    if (barcode.isEmpty) {
      state = state.copyWith(
        barcode: '',
        barcodeLookupState: const BarcodeLookupIdle(),
        existingItems: const <Item>[],
      );
      return;
    }

    state = state.copyWith(
      barcode: barcode,
      barcodeLookupState: BarcodeLookupLoading(barcode),
      errorMessage: null,
    );

    try {
      final resultState = await ref
          .read(barcodeLookupCoordinatorProvider)
          .lookup(barcode);
      final existing = await ref
          .read(itemRepositoryProvider)
          .findByBarcode(barcode);

      String suggestedName = state.productName;
      if (resultState is BarcodeLookupCacheHit) {
        suggestedName = resultState.result.productName;
      } else if (resultState is BarcodeLookupExternalHit) {
        suggestedName = resultState.result.productName;
      }

      state = state.copyWith(
        barcodeLookupState: resultState,
        existingItems: existing,
        productName: suggestedName,
      );
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'capture_barcode_lookup',
          context: ErrorDescription('條碼查詢失敗'),
        ),
      );
      state = state.copyWith(
        barcodeLookupState: BarcodeLookupOfflineMiss(
          barcode,
          reason: error.toString(),
        ),
        errorMessage: '條碼查詢失敗，請手動輸入商品名稱',
      );
    }
  }

  void setExpiryDate(DateTime? date) {
    state = state.copyWith(expiryDate: date);
  }

  void setExpiryConfirmed(bool confirmed) {
    state = state.copyWith(expiryConfirmed: confirmed);
  }

  /// Saves the confirmed item + first lot in a single transaction, and caches
  /// any barcode-to-name mapping with `source = 'USER'` for offline reuse.
  Future<Item?> saveConfirmedItem({
    required String nodeId,
    required String name,
    required double quantity,
    String? barcode,
    DateTime? expiryDate,
    bool? expiryConfirmed,
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      state = state.copyWith(errorMessage: '商品名稱不得為空白');
      return null;
    }
    if (!quantity.isFinite || quantity <= 0) {
      state = state.copyWith(errorMessage: '數量必須為正的有限數');
      return null;
    }
    final trimmedBarcode = (barcode ?? state.barcode).trim();
    final effectiveExpiry = expiryDate ?? state.expiryDate;
    final confirmed = expiryConfirmed ?? state.expiryConfirmed;
    final parsed = state.parsedExpiry;

    // PRD §6.1: every OCR result stays expiry_needs_confirm = 1 until the user
    // explicitly confirms it.
    final needsConfirm =
        effectiveExpiry != null && parsed != null && !confirmed;

    state = state.copyWith(saving: true, errorMessage: null);
    try {
      final item = await ref
          .read(itemRepositoryProvider)
          .createItem(
            nodeId: nodeId,
            name: trimmedName,
            barcode: trimmedBarcode.isEmpty ? null : trimmedBarcode,
            firstLot: LotDraft(
              quantity: quantity,
              expiryDate: effectiveExpiry,
              expiryNeedsConfirm: needsConfirm,
              ocrConfidence: parsed?.confidence,
            ),
          );

      if (trimmedBarcode.isNotEmpty) {
        await ref
            .read(barcodeLookupCoordinatorProvider)
            .saveUserMapping(barcode: trimmedBarcode, productName: trimmedName);
      }

      state = state.copyWith(saving: false);
      return item;
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'capture_save',
          context: ErrorDescription('儲存建檔物品失敗'),
        ),
      );
      state = state.copyWith(saving: false, errorMessage: '儲存失敗，請再試一次');
      return null;
    }
  }
}

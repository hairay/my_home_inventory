import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';
import 'package:my_home_inventory/features/items/presentation/expiry_date_picker.dart';
import 'package:my_home_inventory/features/spaces/application/spaces_providers.dart';

import '../application/capture_controller.dart';
import '../domain/barcode_lookup_state.dart';

/// 單拍建檔與人工確認頁（PRD v1.3 §6.1–6.2，路由 `/capture`）。
///
/// 整合：
/// * 影像路徑輸入／觸發 `OcrService` + `BarcodeService`（透過介面注入）
/// * 條碼離線優先查詢（`barcode_cache`；`USER` 優先權最高）與重複條碼清單
/// * OCR 文字解析、信心等級徽章、關鍵字標示與黃色「請確認到期日」提示
/// * 人工確認儲存（同一交易寫入物品與第一筆批次，並記憶條碼對應名稱）
final class CapturePage extends ConsumerStatefulWidget {
  const CapturePage({super.key});

  @override
  ConsumerState<CapturePage> createState() => _CapturePageState();
}

final class _CapturePageState extends ConsumerState<CapturePage> {
  final TextEditingController _imagePathController = TextEditingController();
  final TextEditingController _barcodeController = TextEditingController();
  final TextEditingController _ocrTextController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _quantityController = TextEditingController(
    text: '1',
  );

  String? _selectedNodeId;
  String? _nameError;
  String? _quantityError;
  String? _nodeError;
  bool _pickingImage = false;
  String? _pickedImagePath;

  @override
  void dispose() {
    _imagePathController.dispose();
    _barcodeController.dispose();
    _ocrTextController.dispose();
    _nameController.dispose();
    _quantityController.dispose();
    super.dispose();
  }

  Future<void> _pickImage({required bool fromCamera}) async {
    if (_pickingImage) return;
    setState(() => _pickingImage = true);
    try {
      final picker = ref.read(imagePickerServiceProvider);
      final String? path = fromCamera
          ? await picker.pickFromCamera()
          : await picker.pickFromGallery();
      if (!mounted || path == null || path.trim().isEmpty) return;
      final trimmed = path.trim();
      setState(() {
        _pickedImagePath = trimmed;
        _imagePathController.text = trimmed;
      });
    } on PlatformException catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'capture_image_picker',
          context: ErrorDescription(fromCamera ? '開啟相機失敗' : '開啟相簿失敗'),
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            fromCamera
                ? '無法開啟相機，請確認相機權限設定：${error.message ?? error.code}'
                : '無法開啟相簿：${error.message ?? error.code}',
          ),
        ),
      );
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'capture_image_picker',
          context: ErrorDescription(fromCamera ? '拍照失敗' : '選擇照片失敗'),
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(fromCamera ? '拍照失敗，請稍後再試' : '選擇照片失敗，請稍後再試')),
      );
    } finally {
      if (mounted) setState(() => _pickingImage = false);
    }
  }

  Future<void> _analyzeImage() async {
    await ref
        .read(captureControllerProvider.notifier)
        .analyzeImage(_imagePathController.text);
    if (!mounted) return;
    final state = ref.read(captureControllerProvider);
    if (state.rawOcrText.isNotEmpty) {
      _ocrTextController.text = state.rawOcrText;
    }
    if (state.barcode.isNotEmpty) {
      _barcodeController.text = state.barcode;
    }
    if (state.productName.isNotEmpty) {
      _nameController.text = state.productName;
    }
  }

  Future<void> _lookupBarcode() async {
    await ref
        .read(captureControllerProvider.notifier)
        .lookupBarcode(_barcodeController.text);
    if (!mounted) return;
    final state = ref.read(captureControllerProvider);
    if (state.productName.isNotEmpty) {
      _nameController.text = state.productName;
    }
  }

  void _parseOcrText() {
    ref
        .read(captureControllerProvider.notifier)
        .parseOcrText(_ocrTextController.text);
  }

  Future<void> _pickExpiryDate(DateTime? current) async {
    final picked = await pickExpiryDate(
      context,
      now: ref.read(clockProvider).now(),
      selected: current,
    );
    if (picked != null && mounted) {
      ref.read(captureControllerProvider.notifier).setExpiryDate(picked);
    }
  }

  Future<void> _save(List<Node> spaces) async {
    final name = _nameController.text.trim();
    final qty = double.tryParse(_quantityController.text.trim());
    final nodeId =
        _selectedNodeId ?? (spaces.isNotEmpty ? spaces.first.id : null);

    setState(() {
      _nameError = name.isEmpty ? '名稱不得為空白' : null;
      _quantityError = (qty == null || !qty.isFinite || qty <= 0)
          ? '數量須為正數'
          : null;
      _nodeError = nodeId == null ? '請先建立空間後再建檔' : null;
    });

    if (_nameError != null || _quantityError != null || _nodeError != null) {
      return;
    }

    final item = await ref
        .read(captureControllerProvider.notifier)
        .saveConfirmedItem(
          nodeId: nodeId!,
          name: name,
          quantity: qty!,
          barcode: _barcodeController.text,
        );
    if (!mounted || item == null) return;
    context.pushReplacement('/items/${item.id}');
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(captureControllerProvider);
    final spacesAsync = ref.watch(spacesProvider);
    final spaces = spacesAsync.value ?? const <Node>[];
    final effectiveNodeId =
        _selectedNodeId ?? (spaces.isNotEmpty ? spaces.first.id : null);

    return Scaffold(
      appBar: AppBar(title: const Text('拍照建檔與確認')),
      body: ListView(
        key: const Key('capture_page_list'),
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          if (state.errorMessage != null) ...<Widget>[
            _StatusBanner(
              key: const Key('capture_error_banner'),
              icon: Icons.error_outline,
              backgroundColor: Theme.of(context).colorScheme.errorContainer,
              foregroundColor: Theme.of(context).colorScheme.onErrorContainer,
              text: state.errorMessage!,
            ),
            const SizedBox(height: 12),
          ],
          _SectionCard(
            title: '1. 影像辨識',
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  FilledButton.tonalIcon(
                    key: const Key('capture_pick_camera_button'),
                    onPressed: _pickingImage
                        ? null
                        : () => _pickImage(fromCamera: true),
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: const Text('拍照'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('capture_pick_gallery_button'),
                    onPressed: _pickingImage
                        ? null
                        : () => _pickImage(fromCamera: false),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('從相簿選擇'),
                  ),
                ],
              ),
              if (_pickedImagePath != null) ...<Widget>[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    height: 140,
                    child: Image.file(
                      File(_pickedImagePath!),
                      key: const Key('capture_image_preview'),
                      fit: BoxFit.cover,
                      errorBuilder:
                          (
                            BuildContext context,
                            Object error,
                            StackTrace? stackTrace,
                          ) => Container(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                            alignment: Alignment.center,
                            child: const Text('已選擇影像（無法顯示預覽）'),
                          ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              TextField(
                key: const Key('capture_image_path_field'),
                controller: _imagePathController,
                onChanged: (String value) {
                  final trimmed = value.trim();
                  if (trimmed.isEmpty && _pickedImagePath != null) {
                    setState(() => _pickedImagePath = null);
                  }
                },
                decoration: InputDecoration(
                  labelText: '影像路徑（可拍照、從相簿選擇或手動輸入）',
                  suffixIcon: _imagePathController.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除影像路徑',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _imagePathController.clear();
                            setState(() => _pickedImagePath = null);
                          },
                        ),
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('capture_analyze_button'),
                onPressed: state.analyzing ? null : _analyzeImage,
                icon: const Icon(Icons.document_scanner_outlined),
                label: Text(state.analyzing ? '辨識中…' : '掃描條碼與效期'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _SectionCard(
            title: '2. 條碼查詢（離線快取優先）',
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: const Key('capture_barcode_field'),
                      controller: _barcodeController,
                      decoration: const InputDecoration(labelText: '商品條碼（可選）'),
                      onSubmitted: (String _) => _lookupBarcode(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    key: const Key('capture_lookup_barcode_button'),
                    onPressed: _lookupBarcode,
                    child: const Text('查詢'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _BarcodeStatusBadge(state: state.barcodeLookupState),
              if (state.existingItems.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  '已有相同條碼的物品（點擊查看避免重複建檔）：',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                for (final item in state.existingItems)
                  ListTile(
                    key: Key('capture_existing_item_${item.id}'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.inventory_2_outlined, size: 18),
                    title: Text(item.name),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push('/items/${item.id}'),
                  ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          _SectionCard(
            title: '3. 效期 OCR 解析與人工確認',
            children: <Widget>[
              TextField(
                key: const Key('capture_ocr_text_field'),
                controller: _ocrTextController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: '包裝文字（可手動輸入或修正後重新解析）',
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('capture_parse_ocr_button'),
                onPressed: _parseOcrText,
                icon: const Icon(Icons.event_available_outlined),
                label: const Text('解析效期'),
              ),
              if (state.parsedExpiry != null) ...<Widget>[
                const SizedBox(height: 8),
                _OcrConfidenceRow(result: state.parsedExpiry!),
              ],
              const SizedBox(height: 8),
              if (state.expiryDate != null &&
                  state.parsedExpiry != null &&
                  !state.expiryConfirmed)
                const _StatusBanner(
                  key: Key('capture_needs_confirm_banner'),
                  icon: Icons.warning_amber_rounded,
                  backgroundColor: Color(0xFFFFF3CD),
                  foregroundColor: Color(0xFF664D03),
                  text: '請確認 OCR 辨識的到期日；未勾選確認前會標記為待確認',
                ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextButton.icon(
                      key: const Key('capture_expiry_button'),
                      onPressed: () => _pickExpiryDate(state.expiryDate),
                      icon: const Icon(Icons.calendar_today_outlined),
                      label: Text(
                        state.expiryDate == null
                            ? '選擇到期日（可選）'
                            : '到期日：${formatIsoDate(state.expiryDate!)}',
                      ),
                    ),
                  ),
                  if (state.expiryDate != null)
                    TextButton(
                      onPressed: () => ref
                          .read(captureControllerProvider.notifier)
                          .setExpiryDate(null),
                      child: const Text('清除'),
                    ),
                ],
              ),
              if (state.expiryDate != null)
                CheckboxListTile(
                  key: const Key('capture_confirm_expiry_checkbox'),
                  contentPadding: EdgeInsets.zero,
                  value: state.expiryConfirmed,
                  onChanged: (bool? value) => ref
                      .read(captureControllerProvider.notifier)
                      .setExpiryConfirmed(value ?? false),
                  title: const Text('我已人工確認到期日正確'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          _SectionCard(
            title: '4. 建檔資訊',
            children: <Widget>[
              TextField(
                key: const Key('capture_name_field'),
                controller: _nameController,
                decoration: InputDecoration(
                  labelText: '物品名稱（必填）',
                  errorText: _nameError,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('capture_quantity_field'),
                controller: _quantityController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: '初始批次數量',
                  errorText: _quantityError,
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                key: const Key('capture_node_dropdown'),
                initialValue: effectiveNodeId,
                decoration: InputDecoration(
                  labelText: '存放空間',
                  errorText: _nodeError,
                ),
                items: <DropdownMenuItem<String>>[
                  for (final node in spaces)
                    DropdownMenuItem<String>(
                      value: node.id,
                      child: Text(node.name),
                    ),
                ],
                onChanged: (String? value) =>
                    setState(() => _selectedNodeId = value),
              ),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('capture_save_button'),
                onPressed: state.saving ? null : () => _save(spaces),
                child: Text(state.saving ? '儲存中…' : '確認並建立物品'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

final class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }
}

final class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    super.key,
    required this.icon,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.text,
  });

  final IconData icon;
  final Color backgroundColor;
  final Color foregroundColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, color: foregroundColor, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: foregroundColor, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

final class _BarcodeStatusBadge extends StatelessWidget {
  const _BarcodeStatusBadge({required this.state});

  final BarcodeLookupState state;

  @override
  Widget build(BuildContext context) {
    final (String label, IconData icon) = switch (state) {
      BarcodeLookupIdle() => ('尚未查詢條碼', Icons.qr_code_2_outlined),
      BarcodeLookupLoading() => ('查詢條碼中…', Icons.hourglass_top_outlined),
      BarcodeLookupCacheHit(:final result) => (
        result.source == BarcodeSource.user
            ? '命中個人條碼記憶（離線 USER）'
            : '命中本機快取（${result.source.storageValue}）',
        Icons.offline_pin_outlined,
      ),
      BarcodeLookupExternalHit(:final result) => (
        '已由外部資料庫帶入（${result.source.storageValue}）',
        Icons.cloud_done_outlined,
      ),
      BarcodeLookupMiss() => ('查無此條碼，手動命名一次後本機將永久記憶', Icons.edit_note_outlined),
      BarcodeLookupOfflineMiss() => (
        '離線且無本機快取，請手動輸入商品名稱',
        Icons.cloud_off_outlined,
      ),
    };
    return Row(
      key: const Key('capture_barcode_status'),
      children: <Widget>[
        Icon(icon, size: 16),
        const SizedBox(width: 6),
        Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
      ],
    );
  }
}

final class _OcrConfidenceRow extends StatelessWidget {
  const _OcrConfidenceRow({required this.result});

  final ParsedExpiryResult result;

  @override
  Widget build(BuildContext context) {
    final (String label, Color color) = switch (result.confidence) {
      OcrConfidence.high => ('高信心', const Color(0xFF198754)),
      OcrConfidence.medium => ('中信心', const Color(0xFFCC8A00)),
      OcrConfidence.low => ('低信心', const Color(0xFFDC3545)),
    };
    final keywordText = result.matchedKeyword == null
        ? ''
        : ' · 關鍵字：${result.matchedKeyword}';
    return Row(
      key: const Key('capture_ocr_confidence_badge'),
      children: <Widget>[
        Chip(
          label: Text(
            '信心：$label',
            style: TextStyle(color: color, fontSize: 12),
          ),
          side: BorderSide(color: color),
          visualDensity: VisualDensity.compact,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            result.expiryDate == null
                ? '未偵測到完整有效日期$keywordText'
                : '建議到期日：${formatIsoDate(result.expiryDate!)}$keywordText',
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ],
    );
  }
}

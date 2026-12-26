import 'dart:io';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/items/domain/item_merge_service.dart';
import 'package:my_home_inventory/features/settings/application/maintenance_provider.dart'
    show mediaBaseDirectoryProvider;
import 'package:my_home_inventory/features/settings/data/csv_inventory_service.dart';

/// 作用中空間／容器清單（供 CSV 匯入目標位置下拉選單使用）。
final _activeNodesForImportProvider = FutureProvider.autoDispose<List<Node>>((
  ref,
) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.nodes)
        ..where((t) => t.deletedAt.isNull())
        ..orderBy([(t) => OrderingTerm.asc(t.materialPath)]))
      .get();
});

/// 作用中物品清單（供重複物品合併下拉選單使用）。
final _activeItemsForMergeProvider = FutureProvider.autoDispose<List<Item>>((
  ref,
) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.items)
        ..where((t) => t.deletedAt.isNull())
        ..orderBy([
          (t) => OrderingTerm.asc(t.name),
          (t) => OrderingTerm.asc(t.id),
        ]))
      .get();
});

/// CSV 匯出／匯入預覽與重複物品合併頁（PRD v1.3 US-06 / US-09，路由 `/settings/export`）。
final class ExportImportPage extends ConsumerStatefulWidget {
  const ExportImportPage({super.key});

  @override
  ConsumerState<ExportImportPage> createState() => _ExportImportPageState();
}

final class _ExportImportPageState extends ConsumerState<ExportImportPage> {
  final TextEditingController _csvInputController = TextEditingController();
  bool _busy = false;
  String? _statusMessage;
  bool _statusIsError = false;
  CsvImportPreview? _preview;
  String? _selectedNodeId;
  String? _keepItemId;
  String? _mergeItemId;

  @override
  void dispose() {
    _csvInputController.dispose();
    super.dispose();
  }

  CsvInventoryService _csvService() =>
      CsvInventoryService(clock: ref.read(clockProvider));

  Future<void> _exportCsv() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final db = ref.read(databaseProvider);
      final csv = await _csvService().exportToCsv(db);
      final baseDir = await ref.read(mediaBaseDirectoryProvider.future);
      final exportsDir = Directory(p.join(baseDir.path, 'exports'));
      await exportsDir.create(recursive: true);
      final stamp = ref
          .read(clockProvider)
          .now()
          .toUtc()
          .toIso8601String()
          .replaceAll(':', '-');
      final outputFile = File(p.join(exportsDir.path, 'inventory_$stamp.csv'));
      await outputFile.writeAsString(csv, flush: true);
      final rowCount = csv
          .trim()
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .length;
      final itemCount = rowCount > 0 ? rowCount - 1 : 0;
      if (!mounted) return;
      _csvInputController.text = csv;
      setState(() {
        _statusMessage = '已匯出 CSV（$itemCount 筆物品）：${outputFile.path}';
        _statusIsError = false;
      });
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'csv_export',
          context: ErrorDescription('匯出 CSV 失敗'),
        ),
      );
      if (!mounted) return;
      setState(() {
        _statusMessage = '匯出 CSV 失敗：$error';
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _previewImport() {
    final content = _csvInputController.text;
    if (content.trim().isEmpty) {
      setState(() {
        _preview = null;
        _statusMessage = '請先貼上 CSV 內容';
        _statusIsError = true;
      });
      return;
    }
    final preview = _csvService().previewImport(content);
    setState(() {
      _preview = preview;
      _statusMessage =
          '預覽完成：有效 ${preview.validRows.length} 列，錯誤 ${preview.errors.length} 列';
      _statusIsError = preview.errors.isNotEmpty && preview.validRows.isEmpty;
    });
  }

  Future<void> _commitImport(List<Node> nodes) async {
    if (_busy) return;
    final preview = _preview;
    if (preview == null || preview.validRows.isEmpty) {
      setState(() {
        _statusMessage = '沒有可匯入的有效資料列，請先執行預覽';
        _statusIsError = true;
      });
      return;
    }
    final targetNodeId =
        _selectedNodeId ?? (nodes.isNotEmpty ? nodes.first.id : null);
    if (targetNodeId == null) {
      setState(() {
        _statusMessage = '請先建立至少一個空間或容器作為匯入位置';
        _statusIsError = true;
      });
      return;
    }

    setState(() {
      _busy = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final result = await _csvService().importCsv(
        ref.read(databaseProvider),
        csvContent: _csvInputController.text,
        defaultNodeId: targetNodeId,
      );
      ref.invalidate(_activeItemsForMergeProvider);
      if (!mounted) return;
      setState(() {
        _preview = null;
        _statusMessage =
            '已匯入 ${result.importedCount} 筆物品'
            '${result.errors.isEmpty ? '' : '（略過 ${result.errors.length} 筆錯誤列）'}';
        _statusIsError = false;
      });
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'csv_import',
          context: ErrorDescription('匯入 CSV 失敗'),
        ),
      );
      if (!mounted) return;
      setState(() {
        _statusMessage = '匯入 CSV 失敗：$error';
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _mergeItems(List<Item> items) async {
    if (_busy) return;
    final keepId = _keepItemId;
    final mergeId = _mergeItemId;
    if (keepId == null || mergeId == null) {
      setState(() {
        _statusMessage = '請同時選擇要保留的主物品與要併入的重複物品';
        _statusIsError = true;
      });
      return;
    }
    if (keepId == mergeId) {
      setState(() {
        _statusMessage = '不可將物品與自己合併';
        _statusIsError = true;
      });
      return;
    }

    final keepName = items
        .firstWhere((e) => e.id == keepId, orElse: () => items.first)
        .name;
    final mergeName = items
        .firstWhere((e) => e.id == mergeId, orElse: () => items.first)
        .name;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        key: const Key('merge_confirm_dialog'),
        title: const Text('確認合併重複物品？'),
        content: Text(
          '將把「$mergeName」的所有批次、照片與標籤併入「$keepName」，並將「$mergeName」移至最近刪除（可整批還原）。',
        ),
        actions: <Widget>[
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('merge_confirm_button'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('確認合併'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final result = await mergeDuplicateItems(
        ref.read(databaseProvider),
        keepItemId: keepId,
        mergeItemId: mergeId,
        clock: ref.read(clockProvider),
      );
      ref.invalidate(_activeItemsForMergeProvider);
      if (!mounted) return;
      setState(() {
        _mergeItemId = null;
        _statusMessage =
            '已合併物品（轉移批次 ${result.movedLotCount} 筆、媒體 ${result.movedMediaCount} 筆）';
        _statusIsError = false;
      });
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'item_merge',
          context: ErrorDescription('合併重複物品失敗'),
        ),
      );
      if (!mounted) return;
      setState(() {
        _statusMessage = '合併失敗：$error';
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final nodesAsync = ref.watch(_activeNodesForImportProvider);
    final itemsAsync = ref.watch(_activeItemsForMergeProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('CSV 匯出匯入與合併')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    '匯出 CSV 清單',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '匯出欄位：name, location_path, barcode, unit, quantity, expiry_date, min_quantity, notes。',
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    key: const Key('csv_export_button'),
                    onPressed: _busy ? null : _exportCsv,
                    icon: const Icon(Icons.download_outlined),
                    label: Text(_busy ? '處理中…' : '匯出 CSV 檔案'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    'CSV 匯入（含預覽與錯誤列報告）',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('csv_input_field'),
                    controller: _csvInputController,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: 'CSV 內容（首列須含 name 欄位）',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  nodesAsync.when(
                    data: (List<Node> nodes) {
                      if (nodes.isEmpty) {
                        return const Text('尚未建立任何空間或容器，請先建立位置後再匯入。');
                      }
                      final currentValue =
                          nodes.any((n) => n.id == _selectedNodeId)
                          ? _selectedNodeId!
                          : nodes.first.id;
                      return DropdownButtonFormField<String>(
                        key: const Key('csv_target_node_dropdown'),
                        initialValue: currentValue,
                        decoration: const InputDecoration(
                          labelText: '匯入目標位置',
                          border: OutlineInputBorder(),
                        ),
                        items: nodes
                            .map(
                              (n) => DropdownMenuItem<String>(
                                value: n.id,
                                child: Text(n.name),
                              ),
                            )
                            .toList(),
                        onChanged: _busy
                            ? null
                            : (String? value) =>
                                  setState(() => _selectedNodeId = value),
                      );
                    },
                    loading: () => const LinearProgressIndicator(),
                    error: (Object error, StackTrace stackTrace) =>
                        Text('載入位置失敗：$error'),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      OutlinedButton.icon(
                        key: const Key('csv_preview_button'),
                        onPressed: _busy ? null : _previewImport,
                        icon: const Icon(Icons.preview_outlined),
                        label: const Text('預覽匯入'),
                      ),
                      FilledButton.tonalIcon(
                        key: const Key('csv_commit_import_button'),
                        onPressed:
                            (_busy ||
                                _preview == null ||
                                _preview!.validRows.isEmpty)
                            ? null
                            : () => _commitImport(
                                nodesAsync.asData?.value ?? const <Node>[],
                              ),
                        icon: const Icon(Icons.upload_outlined),
                        label: const Text('確認匯入有效列'),
                      ),
                    ],
                  ),
                  if (_preview != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Container(
                      key: const Key('csv_preview_summary'),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '有效資料：${_preview!.validRows.length} 列｜錯誤：${_preview!.errors.length} 列',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                          for (final err in _preview!.errors.take(10))
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                err.toString(),
                                style: TextStyle(
                                  color: colors.error,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text('合併重複物品', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  const Text('將重複物品的所有批次、媒體與標籤併入保留物品，並把被合併品項移至最近刪除。'),
                  const SizedBox(height: 12),
                  itemsAsync.when(
                    data: (List<Item> items) {
                      if (items.length < 2) {
                        return const Text('至少需要 2 項物品才能進行合併。');
                      }
                      final keepValue = items.any((e) => e.id == _keepItemId)
                          ? _keepItemId
                          : null;
                      final mergeValue = items.any((e) => e.id == _mergeItemId)
                          ? _mergeItemId
                          : null;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          DropdownButtonFormField<String>(
                            key: const Key('merge_keep_dropdown'),
                            initialValue: keepValue,
                            decoration: const InputDecoration(
                              labelText: '保留的主物品',
                              border: OutlineInputBorder(),
                            ),
                            items: items
                                .map(
                                  (item) => DropdownMenuItem<String>(
                                    value: item.id,
                                    child: Text(item.name),
                                  ),
                                )
                                .toList(),
                            onChanged: _busy
                                ? null
                                : (String? value) =>
                                      setState(() => _keepItemId = value),
                          ),
                          const SizedBox(height: 10),
                          DropdownButtonFormField<String>(
                            key: const Key('merge_source_dropdown'),
                            initialValue: mergeValue,
                            decoration: const InputDecoration(
                              labelText: '要併入的重複物品',
                              border: OutlineInputBorder(),
                            ),
                            items: items
                                .map(
                                  (item) => DropdownMenuItem<String>(
                                    value: item.id,
                                    child: Text(item.name),
                                  ),
                                )
                                .toList(),
                            onChanged: _busy
                                ? null
                                : (String? value) =>
                                      setState(() => _mergeItemId = value),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            key: const Key('merge_items_button'),
                            onPressed: _busy ? null : () => _mergeItems(items),
                            icon: const Icon(Icons.merge_type_outlined),
                            label: const Text('合併重複物品'),
                          ),
                        ],
                      );
                    },
                    loading: () => const LinearProgressIndicator(),
                    error: (Object error, StackTrace stackTrace) =>
                        Text('載入物品失敗：$error'),
                  ),
                ],
              ),
            ),
          ),
          if (_statusMessage != null) ...<Widget>[
            const SizedBox(height: 12),
            Container(
              key: const Key('export_status_message'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _statusIsError
                    ? colors.errorContainer
                    : colors.primaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _statusMessage!,
                style: TextStyle(
                  color: _statusIsError
                      ? colors.onErrorContainer
                      : colors.onPrimaryContainer,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

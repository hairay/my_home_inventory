import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/utils/clock.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/items/domain/lot_draft.dart';

/// Error recorded for a single CSV row during preview or import.
final class CsvRowError {
  const CsvRowError({required this.rowNumber, required this.message});

  /// 1-based CSV row number (header row is 1, first data row is 2).
  final int rowNumber;
  final String message;

  @override
  String toString() => '第 $rowNumber 列：$message';
}

/// Validated data parsed from one CSV row.
final class CsvParsedRow {
  const CsvParsedRow({
    required this.rowNumber,
    required this.name,
    this.barcode,
    this.unit,
    this.quantity,
    this.expiryDate,
    this.minQuantity,
    this.notes,
  });

  final int rowNumber;
  final String name;
  final String? barcode;
  final String? unit;
  final double? quantity;
  final DateTime? expiryDate;
  final double? minQuantity;
  final String? notes;
}

/// Preview produced before committing a CSV import.
final class CsvImportPreview {
  const CsvImportPreview({
    required this.headers,
    required this.validRows,
    required this.errors,
  });

  final List<String> headers;
  final List<CsvParsedRow> validRows;
  final List<CsvRowError> errors;
}

/// Result returned after importing valid rows from a CSV file.
final class CsvImportResult {
  const CsvImportResult({required this.importedCount, required this.errors});

  final int importedCount;
  final List<CsvRowError> errors;
}

/// Pure RFC-4180 CSV export/import service with preview and error reporting.
final class CsvInventoryService {
  const CsvInventoryService({this.clock = const SystemClock()});

  final Clock clock;

  static const List<String> exportHeaders = <String>[
    'name',
    'location_path',
    'barcode',
    'unit',
    'quantity',
    'expiry_date',
    'min_quantity',
    'notes',
  ];

  /// Exports active items (with total quantity, earliest active expiry, and
  /// current location breadcrumb) as RFC-4180 CSV.
  Future<String> exportToCsv(AppDatabase db) async {
    final rows = await db
        .customSelect(
          'SELECT i.id, i.node_id, i.name, i.barcode, i.unit, i.min_quantity, '
          'i.notes, '
          'CAST(COALESCE(SUM(CASE WHEN l.deleted_at IS NULL THEN l.quantity ELSE 0 END), 0) AS REAL) AS total_qty, '
          'MIN(CASE WHEN l.deleted_at IS NULL AND l.quantity > 0 THEN l.expiry_date END) AS earliest_expiry '
          'FROM items i '
          'LEFT JOIN item_lots l ON l.item_id = i.id '
          'WHERE i.deleted_at IS NULL '
          'GROUP BY i.id '
          'ORDER BY i.name ASC, i.id ASC',
          readsFrom: {db.items, db.itemLots},
        )
        .get();

    final buffer = StringBuffer()..writeln(exportHeaders.join(','));
    for (final row in rows) {
      final nodeId = row.read<String>('node_id');
      final locationPath = await nodeBreadcrumb(db, nodeId);
      final cells = <String>[
        row.read<String>('name'),
        locationPath,
        row.readNullable<String>('barcode') ?? '',
        row.readNullable<String>('unit') ?? '',
        row.read<double>('total_qty').toString(),
        row.readNullable<String>('earliest_expiry') ?? '',
        row.readNullable<double>('min_quantity')?.toString() ?? '',
        row.readNullable<String>('notes') ?? '',
      ];
      buffer.writeln(cells.map(_escapeCsvCell).join(','));
    }
    return buffer.toString();
  }

  /// Parses [csvContent] and validates each row without touching the database.
  CsvImportPreview previewImport(String csvContent) {
    final records = _parseCsv(csvContent);
    if (records.isEmpty) {
      return const CsvImportPreview(
        headers: <String>[],
        validRows: <CsvParsedRow>[],
        errors: <CsvRowError>[],
      );
    }

    final headers = records.first.map((h) => h.trim().toLowerCase()).toList();
    final nameIdx = headers.indexOf('name');
    if (nameIdx == -1) {
      return CsvImportPreview(
        headers: headers,
        validRows: const <CsvParsedRow>[],
        errors: const <CsvRowError>[
          CsvRowError(rowNumber: 1, message: '缺少必填欄位 name'),
        ],
      );
    }

    final barcodeIdx = headers.indexOf('barcode');
    final unitIdx = headers.indexOf('unit');
    final qtyIdx = headers.indexOf('quantity');
    final expiryIdx = headers.indexOf('expiry_date');
    final minQtyIdx = headers.indexOf('min_quantity');
    final notesIdx = headers.indexOf('notes');

    final validRows = <CsvParsedRow>[];
    final errors = <CsvRowError>[];

    for (var i = 1; i < records.length; i++) {
      final record = records[i];
      final rowNumber = i + 1;
      if (record.every((cell) => cell.trim().isEmpty)) {
        continue;
      }

      String? cellAt(int index) {
        if (index < 0 || index >= record.length) return null;
        final trimmed = record[index].trim();
        return trimmed.isEmpty ? null : trimmed;
      }

      final name = cellAt(nameIdx);
      if (name == null) {
        errors.add(CsvRowError(rowNumber: rowNumber, message: '品名不得為空白'));
        continue;
      }

      double? quantity;
      final rawQty = cellAt(qtyIdx);
      if (rawQty != null) {
        final parsed = double.tryParse(rawQty);
        if (parsed == null || !parsed.isFinite || parsed < 0) {
          errors.add(
            CsvRowError(rowNumber: rowNumber, message: '數量無效：$rawQty'),
          );
          continue;
        }
        quantity = parsed;
      }

      double? minQuantity;
      final rawMinQty = cellAt(minQtyIdx);
      if (rawMinQty != null) {
        final parsed = double.tryParse(rawMinQty);
        if (parsed == null || !parsed.isFinite || parsed < 0) {
          errors.add(
            CsvRowError(rowNumber: rowNumber, message: '低庫存門檻無效：$rawMinQty'),
          );
          continue;
        }
        minQuantity = parsed;
      }

      DateTime? expiryDate;
      final rawExpiry = cellAt(expiryIdx);
      if (rawExpiry != null) {
        try {
          expiryDate = parseIsoDate(rawExpiry);
        } on FormatException {
          errors.add(
            CsvRowError(
              rowNumber: rowNumber,
              message: '到期日格式須為 YYYY-MM-DD：$rawExpiry',
            ),
          );
          continue;
        }
      }

      validRows.add(
        CsvParsedRow(
          rowNumber: rowNumber,
          name: name,
          barcode: cellAt(barcodeIdx),
          unit: cellAt(unitIdx),
          quantity: quantity,
          expiryDate: expiryDate,
          minQuantity: minQuantity,
          notes: cellAt(notesIdx),
        ),
      );
    }

    return CsvImportPreview(
      headers: headers,
      validRows: validRows,
      errors: errors,
    );
  }

  /// Imports all valid rows from [csvContent] into [defaultNodeId].
  Future<CsvImportResult> importCsv(
    AppDatabase db, {
    required String csvContent,
    required String defaultNodeId,
  }) async {
    final preview = previewImport(csvContent);
    final itemRepo = DriftItemRepository(db, clock: clock);
    final errors = List<CsvRowError>.from(preview.errors);
    var imported = 0;

    for (final row in preview.validRows) {
      final qty = row.quantity;
      final firstLot = (qty != null && qty > 0)
          ? LotDraft(quantity: qty, expiryDate: row.expiryDate)
          : null;
      await itemRepo.createItem(
        nodeId: defaultNodeId,
        name: row.name,
        barcode: row.barcode,
        unit: row.unit,
        minQuantity: row.minQuantity,
        notes: row.notes,
        firstLot: firstLot,
      );
      imported++;
    }

    return CsvImportResult(importedCount: imported, errors: errors);
  }

  String _escapeCsvCell(String value) {
    final needsQuotes =
        value.contains(',') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r');
    if (!needsQuotes) return value;
    return '"${value.replaceAll('"', '""')}"';
  }

  /// RFC-4180 CSV parser supporting quoted fields, escaped quotes, and
  /// CRLF/LF newlines.
  List<List<String>> _parseCsv(String input) {
    final normalized = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final records = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < normalized.length; i++) {
      final ch = normalized[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < normalized.length && normalized[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          cell.write(ch);
        }
      } else if (ch == '"') {
        inQuotes = true;
      } else if (ch == ',') {
        row.add(cell.toString());
        cell.clear();
      } else if (ch == '\n') {
        row.add(cell.toString());
        cell.clear();
        records.add(row);
        row = <String>[];
      } else {
        cell.write(ch);
      }
    }

    if (cell.isNotEmpty || row.isNotEmpty) {
      row.add(cell.toString());
      records.add(row);
    }
    return records;
  }
}

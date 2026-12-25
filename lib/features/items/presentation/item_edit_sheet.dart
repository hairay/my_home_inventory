import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';
import 'package:my_home_inventory/features/items/application/item_actions_provider.dart';
import 'package:my_home_inventory/features/items/domain/item_patch.dart';
import 'package:my_home_inventory/features/items/presentation/expiry_date_picker.dart';

/// 「編輯物品」表單 sheet：可編輯所有**目前可見**的欄位。
///
/// 動態欄位顯示開關（PRD §4、TC-UI-01）：隱藏欄位**不出現在表單、也
/// 不會被送出**（patch 一律 absent）——隱藏欄位的已存值保持不變。表單
/// 開啟當下的顯示偏好即為快照（開啟中不改變欄位集合，避免輸入值丟失；
/// 偏好切換另開「欄位顯示」sheet）。
///
/// m7：表單在呼叫 notifier 前**自行完成所有欄位驗證**（名稱非空白、
/// 提醒天數 1–30、門檻 ≥ 0 且有限；網址不驗證格式）。只有**實際修改**
/// 的欄位進入 [ItemPatch]；清空非必填欄位＝送出 `Value(null)`。欄位皆
/// 未修改時直接關閉，不呼叫 repository。
Future<void> showItemEditSheet(BuildContext context, {required Item item}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext sheetContext) => SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
        ),
        child: ItemEditSheet(item: item),
      ),
    ),
  );
}

final class ItemEditSheet extends ConsumerStatefulWidget {
  const ItemEditSheet({super.key, required this.item});

  /// 要編輯的物品（開啟當下的欄位值）。
  final Item item;

  @override
  ConsumerState<ItemEditSheet> createState() => _ItemEditSheetState();
}

final class _ItemEditSheetState extends ConsumerState<ItemEditSheet> {
  late final FieldVisibility _visibility;
  late final TextEditingController _nameController;
  late final TextEditingController _barcodeController;
  late final TextEditingController _unitController;
  late final TextEditingController _notesController;
  late final TextEditingController _minQuantityController;
  late final TextEditingController _remindDaysController;
  late final TextEditingController _urlController;
  late final TextEditingController _loanedToController;
  DateTime? _warrantyDate;
  DateTime? _loanedDate;
  String? _nameError;
  String? _minQuantityError;
  String? _remindDaysError;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    final Item item = widget.item;
    _visibility =
        ref.read(fieldVisibilityProvider).value ??
        const FieldVisibility.allVisible();
    _nameController = TextEditingController(text: item.name);
    _barcodeController = TextEditingController(text: item.barcode ?? '');
    _unitController = TextEditingController(text: item.unit ?? '');
    _notesController = TextEditingController(text: item.notes ?? '');
    _minQuantityController = TextEditingController(
      text: item.minQuantity == null ? '' : '${item.minQuantity}',
    );
    _remindDaysController = TextEditingController(
      text: item.remindDaysBefore == null ? '' : '${item.remindDaysBefore}',
    );
    _urlController = TextEditingController(text: item.url ?? '');
    _loanedToController = TextEditingController(text: item.loanedTo ?? '');
    _warrantyDate = tryParseIsoDateLenient(item.warrantyDate);
    _loanedDate = tryParseIsoDateLenient(item.loanedDate);
  }

  @override
  void dispose() {
    for (final TextEditingController controller in <TextEditingController>[
      _nameController,
      _barcodeController,
      _unitController,
      _notesController,
      _minQuantityController,
      _remindDaysController,
      _urlController,
      _loanedToController,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  /// 可空文字欄位的 patch：空白 → 有舊值則清空（Value(null)）、無舊值
  /// 則不變更；有值 → 與現值相同則不變更，否則設定為 trim 後新值。
  Value<String?> _nullableTextPatch(TextEditingController controller) {
    final String trimmed = controller.text.trim();
    if (trimmed.isEmpty) {
      return _currentOf(controller) == null
          ? const Value<String>.absent()
          : const Value<String?>(null);
    }
    return trimmed == _currentOf(controller)
        ? const Value<String>.absent()
        : Value<String?>(trimmed);
  }

  /// 欄位建立時的原始值（比對「是否實際修改」用）。
  String? _currentOf(TextEditingController controller) {
    final Item item = widget.item;
    if (identical(controller, _barcodeController)) {
      return item.barcode;
    }
    if (identical(controller, _unitController)) {
      return item.unit;
    }
    if (identical(controller, _notesController)) {
      return item.notes;
    }
    if (identical(controller, _urlController)) {
      return item.url;
    }
    if (identical(controller, _loanedToController)) {
      return item.loanedTo;
    }
    return null;
  }

  Future<void> _pickDate({required bool warranty}) async {
    final DateTime? picked = await pickExpiryDate(
      context,
      now: ref.read(clockProvider).now(),
      selected: warranty ? _warrantyDate : _loanedDate,
    );
    if (picked != null) {
      setState(() {
        if (warranty) {
          _warrantyDate = picked;
        } else {
          _loanedDate = picked;
        }
      });
    }
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    final Item item = widget.item;

    // m7：全部欄位驗證於此完成，錯誤直接路由到對應欄位。
    final String trimmedName = _nameController.text.trim();
    final String? nameError = trimmedName.isEmpty ? '名稱不得為空白' : null;

    String? minQuantityError;
    Value<double?> minQuantityPatch = const Value<double>.absent();
    final String rawMinQuantity = _minQuantityController.text.trim();
    if (_visibility.minQuantity) {
      if (rawMinQuantity.isEmpty) {
        if (item.minQuantity != null) {
          minQuantityPatch = const Value<double?>(null);
        }
      } else {
        final double? value = double.tryParse(rawMinQuantity);
        if (value == null || !value.isFinite || value < 0) {
          minQuantityError = '低庫存門檻須為 0 以上的數字';
        } else if (value != item.minQuantity) {
          minQuantityPatch = Value<double?>(value);
        }
      }
    }

    String? remindDaysError;
    Value<int?> remindDaysPatch = const Value<int>.absent();
    final String rawRemindDays = _remindDaysController.text.trim();
    if (_visibility.remindDaysBefore) {
      if (rawRemindDays.isEmpty) {
        if (item.remindDaysBefore != null) {
          remindDaysPatch = const Value<int?>(null);
        }
      } else {
        final int? value = int.tryParse(rawRemindDays);
        if (value == null || value < 1 || value > 30) {
          remindDaysError = '提醒天數限 1–30';
        } else if (value != item.remindDaysBefore) {
          remindDaysPatch = Value<int?>(value);
        }
      }
    }

    setState(() {
      _nameError = nameError;
      _minQuantityError = minQuantityError;
      _remindDaysError = remindDaysError;
    });
    if (nameError != null ||
        minQuantityError != null ||
        remindDaysError != null) {
      return;
    }

    final ItemPatch patch = ItemPatch(
      name: trimmedName == item.name
          ? const Value<String>.absent()
          : Value<String>(trimmedName),
      notes: _visibility.notes
          ? _nullableTextPatch(_notesController)
          : const Value<String>.absent(),
      barcode: _visibility.barcode
          ? _nullableTextPatch(_barcodeController)
          : const Value<String>.absent(),
      unit: _nullableTextPatch(_unitController),
      url: _visibility.url
          ? _nullableTextPatch(_urlController)
          : const Value<String>.absent(),
      loanedTo: _visibility.loanedTo
          ? _nullableTextPatch(_loanedToController)
          : const Value<String>.absent(),
      minQuantity: minQuantityPatch,
      remindDaysBefore: remindDaysPatch,
      warrantyDate: _visibility.warrantyDate
          ? _datePatch(_warrantyDate, item.warrantyDate)
          : const Value<DateTime>.absent(),
      loanedDate: _visibility.loanedTo
          ? _datePatch(_loanedDate, item.loanedDate)
          : const Value<DateTime>.absent(),
    );

    // 欄位皆未修改：不呼叫 repository（不寫多餘的 UPDATE log）。
    if (patch.isEmpty) {
      Navigator.of(context).pop();
      return;
    }

    setState(() => _submitting = true);
    final bool ok = await ref
        .read(itemActionsProvider.notifier)
        .patchItem(item.id, patch);
    if (ok && mounted) {
      Navigator.of(context).pop();
    } else if (mounted) {
      // 儲存失敗：SnackBar 由詳情頁 listen 呈現；留在 sheet 供重試。
      setState(() => _submitting = false);
    }
  }

  /// 日期欄位的 patch：與原儲存字串相同 → 不變更；不同（含清空為
  /// null）→ 送出新值。日期一律經 `formatIsoDate` 比對，避免時區欄位差異。
  Value<DateTime?> _datePatch(DateTime? picked, String? storedIso) {
    final String? pickedIso = picked == null ? null : formatIsoDate(picked);
    if (pickedIso == storedIso) {
      return const Value<DateTime>.absent();
    }
    return Value<DateTime?>(picked);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Column(
        key: const Key('item_edit_sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text('編輯物品', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          TextField(
            key: const Key('item_edit_name_field'),
            controller: _nameController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: '名稱（必填）',
              errorText: _nameError,
            ),
          ),
          TextField(
            key: const Key('item_edit_unit_field'),
            controller: _unitController,
            decoration: const InputDecoration(labelText: '單位（可選）'),
          ),
          if (_visibility.barcode)
            TextField(
              key: const Key('item_edit_barcode_field'),
              controller: _barcodeController,
              decoration: const InputDecoration(labelText: '條碼（可選）'),
            ),
          if (_visibility.notes)
            TextField(
              key: const Key('item_edit_notes_field'),
              controller: _notesController,
              decoration: const InputDecoration(labelText: '備註（可選）'),
            ),
          if (_visibility.minQuantity)
            TextField(
              key: const Key('item_edit_min_quantity_field'),
              controller: _minQuantityController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: '低庫存門檻（可選）',
                errorText: _minQuantityError,
              ),
            ),
          if (_visibility.remindDaysBefore)
            TextField(
              key: const Key('item_edit_remind_days_field'),
              controller: _remindDaysController,
              keyboardType: const TextInputType.numberWithOptions(),
              decoration: InputDecoration(
                labelText: '到期提醒天數（1–30，可選）',
                errorText: _remindDaysError,
              ),
            ),
          if (_visibility.warrantyDate)
            _DateFieldRow(
              buttonKey: const Key('item_edit_warranty_button'),
              clearKey: const Key('item_edit_warranty_clear'),
              label: '保固期（可選）',
              date: _warrantyDate,
              onPick: () => _pickDate(warranty: true),
              onClear: () => setState(() => _warrantyDate = null),
            ),
          if (_visibility.url)
            TextField(
              key: const Key('item_edit_url_field'),
              controller: _urlController,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: '網址（可選）'),
            ),
          if (_visibility.loanedTo) ...<Widget>[
            TextField(
              key: const Key('item_edit_loaned_to_field'),
              controller: _loanedToController,
              decoration: const InputDecoration(labelText: '借出對象（可選）'),
            ),
            _DateFieldRow(
              buttonKey: const Key('item_edit_loaned_date_button'),
              clearKey: const Key('item_edit_loaned_date_clear'),
              label: '借出日期（可選）',
              date: _loanedDate,
              onPick: () => _pickDate(warranty: false),
              onClear: () => setState(() => _loanedDate = null),
            ),
          ],
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('item_edit_submit'),
            onPressed: _submitting ? null : _submit,
            child: const Text('儲存'),
          ),
        ],
      ),
    );
  }
}

/// 日期欄位列：選擇按鈕（顯示 ISO 日期或提示）＋清除按鈕（有日期時）。
final class _DateFieldRow extends StatelessWidget {
  const _DateFieldRow({
    required this.buttonKey,
    required this.clearKey,
    required this.label,
    required this.date,
    required this.onPick,
    required this.onClear,
  });

  final Key buttonKey;
  final Key clearKey;
  final String label;
  final DateTime? date;
  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: TextButton.icon(
            key: buttonKey,
            onPressed: onPick,
            icon: const Icon(Icons.event_outlined),
            label: Text(
              date == null ? '$label（未設定）' : formatIsoDate(date!),
              textAlign: TextAlign.start,
            ),
          ),
        ),
        if (date != null)
          IconButton(
            key: clearKey,
            tooltip: '清除$label',
            onPressed: onClear,
            icon: const Icon(Icons.clear_outlined),
          ),
      ],
    );
  }
}

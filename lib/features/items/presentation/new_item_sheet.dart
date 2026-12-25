import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/items/application/item_actions_provider.dart';
import 'package:my_home_inventory/features/items/domain/lot_draft.dart';
import 'package:my_home_inventory/features/items/presentation/expiry_date_picker.dart';

/// 「新增物品」表單 sheet（PRD §3.3）：名稱（必填）、條碼、單位、備註、
/// 低庫存門檻、提醒天數（1–30，預設 [kDefaultRemindDaysBefore]），以及
/// 可選的第一個批次（數量、到期日 DatePicker）。
///
/// M5（全有或全無）：物品與第一個批次以 [LotDraft] 一次交給
/// [itemActionsProvider]（repository 於同一交易建立），第二步失敗不會
/// 留下孤兒物品。m7：表單在呼叫 notifier 前**自行完成所有欄位驗證**
/// （名稱、提醒天數 1–30、數量 > 0 且有限、門檻 ≥ 0 且有限），錯誤路由
/// 到對應欄位；repository 的拒絕一律由容器內容頁顯示通用訊息。
Future<void> showNewItemSheet(BuildContext context, {required String nodeId}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext sheetContext) => SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
        ),
        child: NewItemSheet(nodeId: nodeId),
      ),
    ),
  );
}

final class NewItemSheet extends ConsumerStatefulWidget {
  const NewItemSheet({super.key, required this.nodeId});

  /// 目標節點 id（物品將建立於此容器／空間內）。
  final String nodeId;

  @override
  ConsumerState<NewItemSheet> createState() => _NewItemSheetState();
}

final class _NewItemSheetState extends ConsumerState<NewItemSheet> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _barcodeController = TextEditingController();
  final TextEditingController _unitController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();
  final TextEditingController _minQuantityController = TextEditingController();
  final TextEditingController _remindDaysController = TextEditingController(
    text: kDefaultRemindDaysBefore.toString(),
  );
  final TextEditingController _lotQuantityController = TextEditingController();

  DateTime? _expiryDate;
  String? _nameError;
  String? _minQuantityError;
  String? _remindDaysError;
  String? _lotQuantityError;
  bool _submitting = false;

  @override
  void dispose() {
    for (final TextEditingController controller in <TextEditingController>[
      _nameController,
      _barcodeController,
      _unitController,
      _notesController,
      _minQuantityController,
      _remindDaysController,
      _lotQuantityController,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    final String name = _nameController.text.trim();

    // m7：全部欄位驗證於此完成，錯誤直接路由到對應欄位（不以錯誤訊息
    // 字串比對分派）。
    final String? nameError = name.isEmpty ? '名稱不得為空白' : null;

    String? minQuantityError;
    double? minQuantity;
    final String rawMinQuantity = _minQuantityController.text.trim();
    if (rawMinQuantity.isNotEmpty) {
      final double? value = double.tryParse(rawMinQuantity);
      if (value == null || !value.isFinite || value < 0) {
        minQuantityError = '低庫存門檻須為 0 以上的數字';
      } else {
        minQuantity = value;
      }
    }

    String? remindDaysError;
    int? remindDays;
    final String rawRemindDays = _remindDaysController.text.trim();
    if (rawRemindDays.isNotEmpty) {
      final int? value = int.tryParse(rawRemindDays);
      if (value == null || value < 1 || value > 30) {
        remindDaysError = '提醒天數限 1–30';
      } else {
        remindDays = value;
      }
    }

    String? lotQuantityError;
    LotDraft? firstLot;
    final String rawLotQuantity = _lotQuantityController.text.trim();
    if (rawLotQuantity.isNotEmpty) {
      final double? value = double.tryParse(rawLotQuantity);
      if (value == null || !value.isFinite || value <= 0) {
        lotQuantityError = '第一個批次數量須為正數';
      } else {
        firstLot = LotDraft(quantity: value, expiryDate: _expiryDate);
      }
    }

    setState(() {
      _nameError = nameError;
      _minQuantityError = minQuantityError;
      _remindDaysError = remindDaysError;
      _lotQuantityError = lotQuantityError;
    });
    final bool hasError =
        nameError != null ||
        minQuantityError != null ||
        remindDaysError != null ||
        lotQuantityError != null;
    if (hasError) {
      return;
    }

    final String? barcode = _barcodeController.text.trim().isEmpty
        ? null
        : _barcodeController.text.trim();
    final String? unit = _unitController.text.trim().isEmpty
        ? null
        : _unitController.text.trim();
    final String? notes = _notesController.text.trim().isEmpty
        ? null
        : _notesController.text.trim();

    setState(() => _submitting = true);
    final Item? item = await ref
        .read(itemActionsProvider.notifier)
        .createItem(
          nodeId: widget.nodeId,
          name: name,
          barcode: barcode,
          unit: unit,
          notes: notes,
          minQuantity: minQuantity,
          remindDaysBefore: remindDays,
          firstLot: firstLot,
        );
    if (item == null) {
      // 建立失敗：SnackBar 由頁面 listen 呈現（repository 的拒絕一律
      // 通用訊息，m7）；留在 sheet 供修正後重試，物品未被建立（M5）。
      if (mounted) {
        setState(() => _submitting = false);
      }
      return;
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _pickExpiryDate() async {
    final DateTime? picked = await pickExpiryDate(
      context,
      now: ref.watch(clockProvider).now(),
      selected: _expiryDate,
    );
    if (picked != null) {
      setState(() => _expiryDate = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Column(
        key: const Key('new_item_sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text('新增物品', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          TextField(
            key: const Key('new_item_name_field'),
            controller: _nameController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: '名稱（必填）',
              errorText: _nameError,
            ),
            onSubmitted: (String _) => _submit(),
          ),
          TextField(
            key: const Key('new_item_barcode_field'),
            controller: _barcodeController,
            decoration: const InputDecoration(labelText: '條碼（可選）'),
          ),
          TextField(
            key: const Key('new_item_unit_field'),
            controller: _unitController,
            decoration: const InputDecoration(labelText: '單位（可選）'),
          ),
          TextField(
            key: const Key('new_item_notes_field'),
            controller: _notesController,
            decoration: const InputDecoration(labelText: '備註（可選）'),
          ),
          TextField(
            key: const Key('new_item_min_quantity_field'),
            controller: _minQuantityController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '低庫存門檻（可選）',
              errorText: _minQuantityError,
            ),
          ),
          TextField(
            key: const Key('new_item_remind_days_field'),
            controller: _remindDaysController,
            keyboardType: const TextInputType.numberWithOptions(),
            decoration: InputDecoration(
              labelText: '到期提醒天數（1–30，預設 $kDefaultRemindDaysBefore）',
              errorText: _remindDaysError,
            ),
          ),
          const Divider(height: 24),
          Text('第一個批次（可選）', style: Theme.of(context).textTheme.titleSmall),
          TextField(
            key: const Key('new_item_lot_quantity_field'),
            controller: _lotQuantityController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '批次數量',
              errorText: _lotQuantityError,
            ),
          ),
          TextButton.icon(
            key: const Key('new_item_expiry_button'),
            onPressed: _pickExpiryDate,
            icon: const Icon(Icons.event_outlined),
            label: Text(expiryButtonLabel(_expiryDate)),
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('new_item_submit'),
            onPressed: _submitting ? null : _submit,
            child: const Text('建立'),
          ),
        ],
      ),
    );
  }
}

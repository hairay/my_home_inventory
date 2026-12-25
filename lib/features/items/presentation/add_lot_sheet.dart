import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/items/application/item_actions_provider.dart';
import 'package:my_home_inventory/features/items/presentation/expiry_date_picker.dart';

/// 「新增批次」表單 sheet：數量（必填正數且有限，預設 1）與到期日
/// （可選 DatePicker）。建立動作經 [itemActionsProvider]（失敗不關
/// sheet，錯誤 SnackBar 由容器內容頁的 `ref.listen` 呈現）。
Future<void> showAddLotSheet(BuildContext context, {required String itemId}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext sheetContext) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
      ),
      child: SafeArea(child: AddLotSheet(itemId: itemId)),
    ),
  );
}

final class AddLotSheet extends ConsumerStatefulWidget {
  const AddLotSheet({super.key, required this.itemId});

  /// 目標物品 id。
  final String itemId;

  @override
  ConsumerState<AddLotSheet> createState() => _AddLotSheetState();
}

final class _AddLotSheetState extends ConsumerState<AddLotSheet> {
  final TextEditingController _quantityController = TextEditingController(
    text: '1',
  );
  DateTime? _expiryDate;
  String? _quantityError;
  bool _submitting = false;

  @override
  void dispose() {
    _quantityController.dispose();
    super.dispose();
  }

  Future<void> _pickExpiryDate() async {
    final DateTime? picked = await pickExpiryDate(
      context,
      now: ref.read(clockProvider).now(),
      selected: _expiryDate,
    );
    if (picked != null) {
      setState(() => _expiryDate = picked);
    }
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    // m5：數量須為「有限正數」（NaN／Infinity 一律視為格式錯誤）。
    final String rawQuantity = _quantityController.text.trim();
    final double? quantity = double.tryParse(rawQuantity);
    if (quantity == null || !quantity.isFinite || quantity <= 0) {
      setState(() => _quantityError = '數量須為正數');
      return;
    }
    setState(() {
      _quantityError = null;
      _submitting = true;
    });
    final ItemLot? lot = await ref
        .read(itemActionsProvider.notifier)
        .addLot(widget.itemId, quantity: quantity, expiryDate: _expiryDate);
    if (lot != null && mounted) {
      Navigator.of(context).pop();
    } else if (mounted) {
      // 建立失敗：SnackBar 由頁面 listen 呈現；留在 sheet 供重試。
      setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Column(
        key: const Key('add_lot_sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text('新增批次', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          TextField(
            key: const Key('add_lot_quantity_field'),
            controller: _quantityController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '數量',
              errorText: _quantityError,
            ),
            autofocus: true,
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            key: const Key('add_lot_expiry_button'),
            onPressed: _pickExpiryDate,
            icon: const Icon(Icons.event_outlined),
            label: Text(expiryButtonLabel(_expiryDate)),
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('add_lot_submit'),
            onPressed: _submitting ? null : _submit,
            child: const Text('新增'),
          ),
        ],
      ),
    );
  }
}

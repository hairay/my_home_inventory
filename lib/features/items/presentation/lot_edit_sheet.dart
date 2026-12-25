import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/items/application/item_actions_provider.dart';
import 'package:my_home_inventory/features/items/domain/lot_patch.dart';
import 'package:my_home_inventory/features/items/presentation/expiry_date_picker.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';

/// 「編輯批次」表單 sheet（PRD §3.6 批次區）：可修改到期日、單價與
/// 購買日期（皆可清空）。只有**實際修改**的欄位進入 [LotPatch]；欄位皆
/// 未修改時直接關閉。m7：單價於送出前自行驗證（非負且有限），到期日
/// 經 DatePicker 選擇（不含待確認旗標——「請確認」徽章由批次列直接
/// 確認，見 `lot_list.dart`）。
Future<void> showLotEditSheet(BuildContext context, {required ItemLot lot}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext sheetContext) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
      ),
      child: SafeArea(child: LotEditSheet(lot: lot)),
    ),
  );
}

final class LotEditSheet extends ConsumerStatefulWidget {
  const LotEditSheet({super.key, required this.lot});

  /// 要編輯的批次（開啟當下的欄位值）。
  final ItemLot lot;

  @override
  ConsumerState<LotEditSheet> createState() => _LotEditSheetState();
}

final class _LotEditSheetState extends ConsumerState<LotEditSheet> {
  late final TextEditingController _priceController;
  DateTime? _expiryDate;
  DateTime? _purchaseDate;
  String? _priceError;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _priceController = TextEditingController(
      text: widget.lot.price == null ? '' : '${widget.lot.price}',
    );
    _expiryDate = tryParseIsoDateLenient(widget.lot.expiryDate);
    _purchaseDate = tryParseIsoDateLenient(widget.lot.purchaseDate);
  }

  @override
  void dispose() {
    _priceController.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool expiry}) async {
    final DateTime? picked = await pickExpiryDate(
      context,
      now: ref.read(clockProvider).now(),
      selected: expiry ? _expiryDate : _purchaseDate,
    );
    if (picked != null) {
      setState(() {
        if (expiry) {
          _expiryDate = picked;
        } else {
          _purchaseDate = picked;
        }
      });
    }
  }

  /// 日期欄位的 patch：與原儲存字串相同 → 不變更；不同（含清空為
  /// null）→ 送出新值（詳情同 `item_edit_sheet`）。
  Value<DateTime?> _datePatch(DateTime? picked, String? storedIso) {
    final String? pickedIso = picked == null ? null : formatIsoDate(picked);
    if (pickedIso == storedIso) {
      return const Value<DateTime>.absent();
    }
    return Value<DateTime?>(picked);
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    final ItemLot lot = widget.lot;

    // m7：單價驗證（可清空；有值須為非負的有限數）。
    String? priceError;
    Value<double?> pricePatch = const Value<double>.absent();
    final String rawPrice = _priceController.text.trim();
    if (rawPrice.isEmpty) {
      if (lot.price != null) {
        pricePatch = const Value<double?>(null);
      }
    } else {
      final double? value = double.tryParse(rawPrice);
      if (value == null || !value.isFinite || value < 0) {
        priceError = '單價須為 0 以上的數字';
      } else if (value != lot.price) {
        pricePatch = Value<double?>(value);
      }
    }

    setState(() => _priceError = priceError);
    if (priceError != null) {
      return;
    }

    final LotPatch patch = LotPatch(
      expiryDate: _datePatch(_expiryDate, lot.expiryDate),
      price: pricePatch,
      purchaseDate: _datePatch(_purchaseDate, lot.purchaseDate),
    );
    if (patch.isEmpty) {
      Navigator.of(context).pop();
      return;
    }

    setState(() => _submitting = true);
    final bool ok = await ref
        .read(itemActionsProvider.notifier)
        .updateLot(lot.id, patch);
    if (ok && mounted) {
      Navigator.of(context).pop();
    } else if (mounted) {
      // 儲存失敗：SnackBar 由詳情頁 listen 呈現；留在 sheet 供重試。
      setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Column(
        key: const Key('lot_edit_sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text('編輯批次', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          _DateRow(
            buttonKey: const Key('lot_edit_expiry_button'),
            clearKey: const Key('lot_edit_expiry_clear'),
            label: '到期日',
            date: _expiryDate,
            onPick: () => _pickDate(expiry: true),
            onClear: () => setState(() => _expiryDate = null),
          ),
          _DateRow(
            buttonKey: const Key('lot_edit_purchase_button'),
            clearKey: const Key('lot_edit_purchase_clear'),
            label: '購買日期',
            date: _purchaseDate,
            onPick: () => _pickDate(expiry: false),
            onClear: () => setState(() => _purchaseDate = null),
          ),
          TextField(
            key: const Key('lot_edit_price_field'),
            controller: _priceController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '單價（可選）',
              errorText: _priceError,
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('lot_edit_submit'),
            onPressed: _submitting ? null : _submit,
            child: const Text('儲存'),
          ),
        ],
      ),
    );
  }
}

/// 日期欄位列：選擇按鈕（顯示 ISO 日期或提示）＋清除按鈕（有日期時）。
final class _DateRow extends StatelessWidget {
  const _DateRow({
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

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/items/application/item_providers.dart';
import 'package:my_home_inventory/features/tags/application/tag_actions_provider.dart';
import 'package:my_home_inventory/features/tags/application/tag_providers.dart'
    show activeTagsProvider;

/// 「管理標籤」sheet（PRD §3.6 標籤區）：列出全部作用中標籤並以勾選
/// 附加／移除（每次切換經 `TagRepository.attachTag`／`detachTag`，同
/// 交易刷新 FTS），並提供「輸入新標籤名稱建立並附加」入口。動作失敗
/// 時 sheet 留在原處（錯誤 SnackBar 由物品詳情頁的 `ref.listen`
/// 呈現），不靜默。
Future<void> showTagManagerSheet(
  BuildContext context, {
  required String itemId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext sheetContext) =>
        SafeArea(child: TagManagerSheet(itemId: itemId)),
  );
}

final class TagManagerSheet extends ConsumerStatefulWidget {
  const TagManagerSheet({super.key, required this.itemId});

  /// 目標物品 id。
  final String itemId;

  @override
  ConsumerState<TagManagerSheet> createState() => _TagManagerSheetState();
}

final class _TagManagerSheetState extends ConsumerState<TagManagerSheet> {
  final TextEditingController _newTagController = TextEditingController();

  /// 動作進行中旗標：建立（`_createAndAttach`）與勾選切換（`_toggle`）
  /// 共用——進行中不重複觸發（建立鈕與 checkbox `onChanged` 皆為 null），
  /// 保證 state 的 Loading→Data/Error 轉移不交錯。
  bool _busy = false;

  @override
  void dispose() {
    _newTagController.dispose();
    super.dispose();
  }

  /// 建立新標籤（同名作用中標籤直接回用）並附加到物品。
  Future<void> _createAndAttach() async {
    if (_busy) {
      return;
    }
    final String name = _newTagController.text.trim();
    if (name.isEmpty) {
      return;
    }
    setState(() => _busy = true);
    final TagActionsNotifier actions = ref.read(tagActionsProvider.notifier);
    final Tag? tag = await actions.findOrCreate(name);
    final bool attached = tag != null
        ? await actions.attach(widget.itemId, tag.id)
        : false;
    if (mounted) {
      // 成功（建立與附加都完成）→ 清空輸入；失敗 → 保留輸入供修正，
      // 錯誤訊息由詳情頁 listen 呈現。
      setState(() {
        _busy = false;
        if (attached) {
          _newTagController.clear();
        }
      });
    }
  }

  /// 勾選切換：附加（勾選）或移除（取消勾選）。動作進行中不再觸發。
  Future<void> _toggle(Tag tag, bool attached) async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    final TagActionsNotifier actions = ref.read(tagActionsProvider.notifier);
    if (attached) {
      await actions.attach(widget.itemId, tag.id);
    } else {
      await actions.detach(widget.itemId, tag.id);
    }
    if (mounted) {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<Tag>> activeTagsAsync = ref.watch(activeTagsProvider);
    final AsyncValue<List<Tag>> itemTagsAsync = ref.watch(
      itemTagsProvider(widget.itemId),
    );
    final Set<String> attachedIds = (itemTagsAsync.value ?? const <Tag>[])
        .map((Tag tag) => tag.id)
        .toSet();
    return SafeArea(
      child: Column(
        key: const Key('tag_manager_sheet'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '管理標籤',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  key: const Key('tag_manager_close'),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                  tooltip: '關閉',
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: const Key('tag_new_name_field'),
                    controller: _newTagController,
                    decoration: const InputDecoration(
                      labelText: '新標籤名稱',
                      isDense: true,
                    ),
                    onSubmitted: (String _) => _createAndAttach(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  key: const Key('tag_new_submit'),
                  onPressed: _busy ? null : _createAndAttach,
                  icon: const Icon(Icons.add),
                  label: const Text('建立並附加'),
                ),
              ],
            ),
          ),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: activeTagsAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(32),
                  child: CircularProgressIndicator(),
                ),
                error: (Object error, StackTrace stackTrace) => Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    '載入標籤失敗，請關閉後再試',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                data: (List<Tag> tags) {
                  if (tags.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        '還沒有標籤，輸入名稱建立第一個',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    );
                  }
                  return ListView(
                    shrinkWrap: true,
                    children: <Widget>[
                      for (final Tag tag in tags)
                        CheckboxListTile(
                          key: Key('tag_check_${tag.id}'),
                          title: Text(tag.name),
                          value: attachedIds.contains(tag.id),
                          // 動作進行中停用勾選（不重複觸發 attach/detach）。
                          onChanged: _busy
                              ? null
                              : (bool? checked) =>
                                    _toggle(tag, checked ?? false),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

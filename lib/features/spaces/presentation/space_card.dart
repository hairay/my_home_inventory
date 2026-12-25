import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/spaces/application/node_actions_provider.dart';
import 'package:my_home_inventory/features/spaces/application/spaces_providers.dart';
import 'package:my_home_inventory/features/spaces/presentation/delete_node_flow.dart';
import 'package:my_home_inventory/features/spaces/presentation/rename_node_dialog.dart';
import 'package:my_home_inventory/features/spaces/presentation/space_template.dart';

/// 總覽頁的空間卡片：範本顏色圖示＋名稱＋「N 件物品 · M 個容器」。
///
/// 點擊導向 `/spaces/<id>`；右上選單提供改名／刪除（一律經
/// nodeActionsProvider，Widget 不直接呼叫 repository）。
final class SpaceCard extends ConsumerWidget {
  const SpaceCard({super.key, required this.node});

  final Node node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final int itemCount =
        ref.watch(subtreeItemCountProvider(node.id)).value ?? 0;
    final int containerCount =
        ref.watch(childContainerCountProvider(node.id)).value ?? 0;
    final Color color = resolveNodeColor(node);
    return Card(
      child: InkWell(
        key: Key('space_card_${node.id}'),
        onTap: () => context.push('/spaces/${node.id}'),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(resolveNodeIcon(node), color: color, size: 22),
                  ),
                  const Spacer(),
                  _SpaceCardMenu(
                    node: node,
                    itemCount: itemCount,
                    containerCount: containerCount,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                node.name,
                key: Key('space_card_name_${node.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 2),
              Text(
                '$itemCount 件物品 · $containerCount 個容器',
                key: Key('space_card_stats_${node.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 卡片右上選單：改名／刪除。 notifier 與 ScaffoldMessenger 於任何
/// await 前先取得，避免卡片被資料流重建／卸載後使用失效的 context。
final class _SpaceCardMenu extends ConsumerWidget {
  const _SpaceCardMenu({
    required this.node,
    required this.itemCount,
    required this.containerCount,
  });

  final Node node;
  final int itemCount;
  final int containerCount;

  Future<void> _handleAction(
    BuildContext context,
    WidgetRef ref,
    String action,
  ) async {
    final NodeActionsNotifier actions = ref.read(nodeActionsProvider.notifier);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    switch (action) {
      case 'rename':
        final String? newName = await showRenameNodeDialog(
          context,
          initialName: node.name,
        );
        if (newName != null) {
          await actions.renameNode(node.id, newName);
        }
      case 'delete':
        final bool deleted = await confirmDeleteNode(
          context,
          actions: actions,
          node: node,
          itemCount: itemCount,
          containerCount: containerCount,
        );
        if (deleted) {
          messenger.showSnackBar(
            SnackBar(content: Text('已刪除「${node.name}」，30 天內可從最近刪除還原')),
          );
        }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<String>(
      key: Key('space_card_menu_${node.id}'),
      tooltip: '空間動作',
      itemBuilder: (BuildContext menuContext) => const <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'rename',
          key: Key('space_menu_rename_item'),
          child: Row(
            children: <Widget>[
              Icon(Icons.edit, size: 18),
              SizedBox(width: 8),
              Text('改名'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'delete',
          key: Key('space_menu_delete_item'),
          child: Row(
            children: <Widget>[
              Icon(Icons.delete_outline, size: 18),
              SizedBox(width: 8),
              Text('刪除'),
            ],
          ),
        ),
      ],
      onSelected: (String action) => _handleAction(context, ref, action),
    );
  }
}

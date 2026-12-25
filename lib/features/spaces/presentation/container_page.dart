import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/model/sort_mode.dart';
import 'package:my_home_inventory/core/model/view_mode.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/features/items/application/item_actions_provider.dart';
import 'package:my_home_inventory/features/items/application/item_error_messages.dart';
import 'package:my_home_inventory/features/items/application/item_providers.dart';
import 'package:my_home_inventory/features/items/domain/item_summary.dart';
import 'package:my_home_inventory/features/items/presentation/item_grid_view.dart';
import 'package:my_home_inventory/features/items/presentation/item_list_view.dart';
import 'package:my_home_inventory/features/items/presentation/new_item_sheet.dart';
import 'package:my_home_inventory/features/spaces/application/container_providers.dart';
import 'package:my_home_inventory/features/spaces/application/node_actions_provider.dart';
import 'package:my_home_inventory/features/spaces/application/node_error_messages.dart';
import 'package:my_home_inventory/features/spaces/application/spaces_providers.dart';
import 'package:my_home_inventory/features/spaces/presentation/breadcrumb_bar.dart';
import 'package:my_home_inventory/features/spaces/presentation/delete_node_flow.dart';
import 'package:my_home_inventory/features/spaces/presentation/move_node_sheet.dart';
import 'package:my_home_inventory/features/spaces/presentation/new_container_sheet.dart';
import 'package:my_home_inventory/features/spaces/presentation/rename_node_dialog.dart';
import 'package:my_home_inventory/features/spaces/presentation/space_template.dart';

/// 容器內容頁（PRD §3 頁面 3）：麵包屑導覽、網格／條列雙視圖、排序、
/// 條列快速加減與批次展開、新增物品／容器。空間（根節點）共用本頁
/// （`/spaces/<spaceId>`），但溢位選單不提供「搬移」（空間只能位於
/// 根層）。所有資料與動作皆經 application 層 provider。
final class ContainerPage extends ConsumerWidget {
  const ContainerPage({super.key, required this.nodeId});

  /// 容器（或空間）的節點 id。
  final String nodeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 動作失敗（nodeActions／itemActions）一律以 SnackBar 呈現，不靜默。
    // quickQuantity 的失敗由物品列（觸發處）呈現更精確的「尚無批次」
    // 訊息與「新增批次」動作，此處不重複監聽以免雙 SnackBar。
    ref.listen(nodeActionsProvider, (
      AsyncValue<void>? previous,
      AsyncValue<void> next,
    ) {
      next.whenOrNull(
        error: (Object error, StackTrace stackTrace) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(nodeActionErrorMessage(error))),
          );
        },
      );
    });
    ref.listen(itemActionsProvider, (
      AsyncValue<void>? previous,
      AsyncValue<void> next,
    ) {
      next.whenOrNull(
        error: (Object error, StackTrace stackTrace) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(itemActionErrorMessage(error))),
          );
        },
      );
    });

    final AsyncValue<Node?> nodeAsync = ref.watch(nodeProvider(nodeId));
    final AsyncValue<List<BreadcrumbCrumb>> breadcrumbAsync = ref.watch(
      breadcrumbProvider(nodeId),
    );
    final AsyncValue<List<Node>> containersAsync = ref.watch(
      childContainersProvider(nodeId),
    );
    final AsyncValue<List<ItemSummary>> itemsAsync = ref.watch(
      sortedItemSummariesProvider(nodeId),
    );
    final ViewMode viewMode =
        ref.watch(viewModeProvider).value ?? kDefaultViewMode;
    final SortMode sortMode =
        ref.watch(sortModeProvider).value ?? kDefaultSortMode;
    final Node? node = nodeAsync.value;
    final bool isContainer =
        node != null && node.nodeType == NodeType.container.storageValue;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          node?.name ?? '容器內容',
          key: const Key('container_page_title'),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(kBreadcrumbBarHeight),
          child: breadcrumbAsync.when(
            data: (List<BreadcrumbCrumb> crumbs) =>
                BreadcrumbBar(crumbs: crumbs),
            // getAncestors 以空清單表達缺失、不拋例外；此兩分支僅防禦，
            // 不讓單一麵包屑問題打垮整頁（資料區有自己的載入／錯誤狀態）。
            loading: () => const SizedBox(height: kBreadcrumbBarHeight),
            error: (Object error, StackTrace stackTrace) =>
                const SizedBox(height: kBreadcrumbBarHeight),
          ),
        ),
        actions: <Widget>[
          _SortMenuButton(current: sortMode),
          _ViewModeToggle(viewMode: viewMode),
          if (node != null) _OverflowMenu(node: node, isContainer: isContainer),
          const SizedBox(width: 4),
        ],
      ),
      body: nodeAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) =>
            _ErrorState(onRetry: () => ref.invalidate(nodeProvider(nodeId))),
        data: (Node? node) {
          if (node == null) {
            return const _MissingNodeState();
          }
          return _Body(
            nodeId: nodeId,
            containersAsync: containersAsync,
            itemsAsync: itemsAsync,
            viewMode: viewMode,
          );
        },
      ),
    );
  }
}

/// 頁面主體：上方「容器」區（子容器籤條）＋下方「物品」區（依視圖模式）。
final class _Body extends ConsumerWidget {
  const _Body({
    required this.nodeId,
    required this.containersAsync,
    required this.itemsAsync,
    required this.viewMode,
  });

  final String nodeId;
  final AsyncValue<List<Node>> containersAsync;
  final AsyncValue<List<ItemSummary>> itemsAsync;
  final ViewMode viewMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return itemsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (Object error, StackTrace stackTrace) => _ErrorState(
        onRetry: () => ref.invalidate(itemSummariesProvider(nodeId)),
      ),
      data: (List<ItemSummary> items) {
        final List<Node> containers = containersAsync.value ?? const <Node>[];
        if (containers.isEmpty && items.isEmpty) {
          return _EmptyState(
            onAddContainer: () =>
                showNewContainerSheet(context, parentId: nodeId),
            onAddItem: () => showNewItemSheet(context, nodeId: nodeId),
          );
        }
        // 時鐘由 provider 注入：測試以 FixedClock 取得與種子資料一致的
        // 「今天」。
        final DateTime now = ref.watch(clockProvider).now();
        return ListView(
          key: const Key('container_body'),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: <Widget>[
            if (containers.isNotEmpty) ...<Widget>[
              _SectionHeader(label: '容器', count: containers.length),
              for (final Node child in containers) _ContainerChip(node: child),
            ],
            if (items.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              _SectionHeader(label: '物品', count: items.length),
              if (viewMode == ViewMode.grid)
                ItemGridView(summaries: items, now: now)
              else
                ItemListView(summaries: items, now: now),
            ],
          ],
        );
      },
    );
  }
}

/// 區塊標題（「容器」「物品」＋筆數）。
final class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: <Widget>[
          Text(
            label,
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(color: Theme.of(context).colorScheme.primary),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 子容器籤條：點擊 `context.push('/spaces/<childId>')` 進入子容器。
final class _ContainerChip extends StatelessWidget {
  const _ContainerChip({required this.node});

  final Node node;

  @override
  Widget build(BuildContext context) {
    final Color color = resolveNodeColor(node);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        key: Key('container_chip_${node.id}'),
        leading: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.15),
            shape: BoxShape.circle,
          ),
          child: Icon(resolveNodeIcon(node), color: color, size: 20),
        ),
        title: Text(
          node.name,
          key: Key('container_chip_name_${node.id}'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push('/spaces/${node.id}'),
      ),
    );
  }
}

/// 排序選單（名稱／到期日／數量／更新時間），寫入全 App 偏好。
final class _SortMenuButton extends ConsumerWidget {
  const _SortMenuButton({required this.current});

  final SortMode current;

  static const List<(SortMode, String)> _options = <(SortMode, String)>[
    (SortMode.name, '名稱'),
    (SortMode.expiry, '到期日'),
    (SortMode.quantity, '數量'),
    (SortMode.updatedAt, '更新時間'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<SortMode>(
      key: const Key('sort_menu_button'),
      tooltip: '排序',
      icon: const Icon(Icons.sort),
      onSelected: (SortMode mode) async {
        await ref.read(sortModeProvider.notifier).set(mode);
      },
      itemBuilder: (BuildContext menuContext) => <PopupMenuEntry<SortMode>>[
        for (final (SortMode mode, String label) in _options)
          PopupMenuItem<SortMode>(
            value: mode,
            key: Key('sort_option_${mode.name}'),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 20,
                  child: mode == current
                      ? const Icon(Icons.check, size: 18)
                      : null,
                ),
                Text(label),
              ],
            ),
          ),
      ],
    );
  }
}

/// 視圖切換（網格／條列），寫入全 App 偏好。
final class _ViewModeToggle extends ConsumerWidget {
  const _ViewModeToggle({required this.viewMode});

  final ViewMode viewMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool isGrid = viewMode == ViewMode.grid;
    return IconButton(
      key: const Key('view_mode_toggle'),
      tooltip: isGrid ? '切換為條列' : '切換為網格',
      icon: Icon(isGrid ? Icons.view_list : Icons.grid_view_outlined),
      onPressed: () async {
        await ref
            .read(viewModeProvider.notifier)
            .set(isGrid ? ViewMode.list : ViewMode.grid);
      },
    );
  }
}

/// 溢位選單：新增容器、新增物品、改名、（容器才顯示）搬移、刪除。
/// 刪除／搬移「目前所在的容器」成功後返回上一頁（無上一頁時回空間總覽）。
final class _OverflowMenu extends ConsumerWidget {
  const _OverflowMenu({required this.node, required this.isContainer});

  final Node node;
  final bool isContainer;

  Future<void> _handleAction(
    BuildContext context,
    WidgetRef ref,
    String action,
  ) async {
    final NodeActionsNotifier nodeActions = ref.read(
      nodeActionsProvider.notifier,
    );
    switch (action) {
      case 'add_container':
        await showNewContainerSheet(context, parentId: node.id);
      case 'add_item':
        await showNewItemSheet(context, nodeId: node.id);
      case 'rename':
        final String? newName = await showRenameNodeDialog(
          context,
          initialName: node.name,
        );
        if (newName != null && context.mounted) {
          await nodeActions.renameNode(node.id, newName);
        }
      case 'move':
        final bool moved = await showMoveNodeSheet(context, node.id);
        if (moved && context.mounted) {
          _popOrGoHome(context);
        }
      case 'delete':
        // M1：autoDispose 的 StreamProvider 未被 watch 時 `.value` 恆為
        // null（物品數誤判為 0，失去 §4.2 的分流）。改以 `.future` 取得
        // 首筆資料後再進確認流程。
        final int itemCount = await ref.read(
          subtreeItemCountProvider(node.id).future,
        );
        final int containerCount = await ref.read(
          childContainerCountProvider(node.id).future,
        );
        if (!context.mounted) {
          return;
        }
        final bool deleted = await confirmDeleteNode(
          context,
          actions: nodeActions,
          node: node,
          itemCount: itemCount,
          containerCount: containerCount,
        );
        if (deleted && context.mounted) {
          _popOrGoHome(context);
        }
    }
  }

  /// 刪除／搬移目前所在的容器成功後返回上一頁；從深層返回（或直接以
  /// 路由開啟、無上一頁）時回空間總覽。
  void _popOrGoHome(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/spaces');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // M1：保持物品數／容器數 provider 的訂閱（autoDispose 無監聽者會在
    // loading 中被 dispose），delete 分支以 `.future` 讀值才不會失敗。
    ref.watch(subtreeItemCountProvider(node.id));
    ref.watch(childContainerCountProvider(node.id));
    return PopupMenuButton<String>(
      key: const Key('container_overflow_menu'),
      tooltip: isContainer ? '容器動作' : '空間動作',
      itemBuilder: (BuildContext menuContext) => <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'add_container',
          key: const Key('menu_add_container'),
          child: Row(
            children: const <Widget>[
              Icon(Icons.create_new_folder_outlined, size: 18),
              SizedBox(width: 8),
              Text('新增容器'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'add_item',
          key: const Key('menu_add_item'),
          child: Row(
            children: const <Widget>[
              Icon(Icons.add_shopping_cart_outlined, size: 18),
              SizedBox(width: 8),
              Text('新增物品'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'rename',
          key: const Key('menu_rename'),
          child: Row(
            children: const <Widget>[
              Icon(Icons.edit, size: 18),
              SizedBox(width: 8),
              Text('改名'),
            ],
          ),
        ),
        if (isContainer)
          PopupMenuItem<String>(
            value: 'move',
            key: const Key('menu_move'),
            child: Row(
              children: const <Widget>[
                Icon(Icons.drive_file_move_outlined, size: 18),
                SizedBox(width: 8),
                Text('搬移'),
              ],
            ),
          ),
        PopupMenuItem<String>(
          value: 'delete',
          key: const Key('menu_delete'),
          child: Row(
            children: const <Widget>[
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

/// 空狀態：說明文字＋「新增物品」「新增容器」。
final class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAddContainer, required this.onAddItem});

  final VoidCallback onAddContainer;
  final VoidCallback onAddItem;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        key: const Key('container_empty_state'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.inventory_2_outlined,
            size: 56,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text('這裡還是空的', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          const Text('新增容器或物品，開始整理'),
          const SizedBox(height: 16),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              FilledButton.tonalIcon(
                key: const Key('empty_add_container_button'),
                onPressed: onAddContainer,
                icon: const Icon(Icons.create_new_folder_outlined),
                label: const Text('新增容器'),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                key: const Key('empty_add_item_button'),
                onPressed: onAddItem,
                icon: const Icon(Icons.add),
                label: const Text('新增物品'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 載入失敗狀態：說明＋重試。
final class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        key: const Key('container_error_state'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.error_outline, size: 48),
          const SizedBox(height: 12),
          const Text('載入容器內容失敗'),
          const SizedBox(height: 16),
          FilledButton(onPressed: onRetry, child: const Text('重試')),
        ],
      ),
    );
  }
}

/// 節點不存在（或已軟刪除）狀態：提供「返回空間總覽」按鈕（M6：直接
/// 以路由進入已刪除節點時的導航出路）。
final class _MissingNodeState extends StatelessWidget {
  const _MissingNodeState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        key: const Key('container_missing_state'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.folder_off_outlined, size: 48),
          const SizedBox(height: 12),
          const Text('找不到這個容器，可能已被刪除'),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('missing_back_to_spaces'),
            onPressed: () => context.go('/spaces'),
            child: const Text('返回空間總覽'),
          ),
        ],
      ),
    );
  }
}

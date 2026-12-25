import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/spaces/application/node_actions_provider.dart';
import 'package:my_home_inventory/features/spaces/application/node_error_messages.dart';
import 'package:my_home_inventory/features/spaces/application/spaces_providers.dart';
import 'package:my_home_inventory/features/spaces/presentation/space_card.dart';
import 'package:my_home_inventory/features/spaces/presentation/space_template_sheet.dart';

/// 空間與容器總覽（PRD §3 頁面 2）：空間卡片格狀列表＋
/// 「新增空間」（8 大範本）。資料與動作一律經 application 層 provider。
final class SpacesPage extends ConsumerWidget {
  const SpacesPage({super.key});

  Future<void> _startCreateFlow(BuildContext context, WidgetRef ref) async {
    final NodeActionsNotifier actions = ref.read(nodeActionsProvider.notifier);
    final (TemplateType, String)? result = await showSpaceTemplateSheet(
      context,
    );
    if (result == null) {
      return;
    }
    final (TemplateType type, String name) = result;
    await actions.createSpace(name, type);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 動作失敗（破壞性操作被拒等）一律以 SnackBar 呈現，不靜默。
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
    final AsyncValue<List<Node>> spacesAsync = ref.watch(spacesProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('空間與容器'),
        actions: <Widget>[
          TextButton.icon(
            key: const Key('add_space_button'),
            onPressed: () => _startCreateFlow(context, ref),
            icon: const Icon(Icons.add),
            label: const Text('新增空間'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: spacesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) =>
            _SpacesError(onRetry: () => ref.invalidate(spacesProvider)),
        data: (List<Node> spaces) => spaces.isEmpty
            ? _EmptySpaces(onAdd: () => _startCreateFlow(context, ref))
            : GridView.count(
                key: const Key('spaces_grid'),
                crossAxisCount: 2,
                padding: const EdgeInsets.all(16),
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.05,
                children: <Widget>[
                  for (final Node space in spaces) SpaceCard(node: space),
                ],
              ),
      ),
    );
  }
}

/// 空狀態：說明文字＋「新增空間」按鈕。
final class _EmptySpaces extends StatelessWidget {
  const _EmptySpaces({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        key: const Key('spaces_empty_state'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.space_dashboard_outlined,
            size: 56,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text('還沒有任何空間', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            '建立第一個空間，開始整理你的物品',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('empty_add_space_button'),
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: const Text('新增空間'),
          ),
        ],
      ),
    );
  }
}

/// 載入失敗狀態：說明＋重試。
final class _SpacesError extends StatelessWidget {
  const _SpacesError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        key: const Key('spaces_error_state'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.error_outline, size: 48),
          const SizedBox(height: 12),
          const Text('載入空間失敗'),
          const SizedBox(height: 16),
          FilledButton(onPressed: onRetry, child: const Text('重試')),
        ],
      ),
    );
  }
}

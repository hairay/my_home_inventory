import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/features/spaces/application/container_providers.dart';

/// AppBar.bottom 的麵包屑列高度。
const double kBreadcrumbBarHeight = 40;

/// 麵包屑導覽列（PRD §3.3）：祖先由根到目前（含自身）橫向排列，層與層
/// 之間以 chevron 分隔。中間各層可點擊（`context.go('/spaces/<id>')`；
/// M3 起 `/spaces/:nodeId` 為空間分頁的子路由，go 後 branch 堆疊為
/// [空間總覽, 容器（祖先）]，AppBar 返回鍵回總覽）；最後一段（目前節點）
/// 顯示為灰色不可點。
final class BreadcrumbBar extends StatelessWidget {
  const BreadcrumbBar({super.key, required this.crumbs});

  /// 根 → 目前的麵包屑；空清單（節點缺失／鏈斷裂）整列不顯示。
  final List<BreadcrumbCrumb> crumbs;

  @override
  Widget build(BuildContext context) {
    if (crumbs.isEmpty) {
      return const SizedBox.shrink();
    }
    final ColorScheme colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: kBreadcrumbBarHeight,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          key: const Key('breadcrumb_bar'),
          children: <Widget>[
            for (int i = 0; i < crumbs.length; i++) ...<Widget>[
              if (i > 0)
                Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
              TextButton(
                key: Key('breadcrumb_${crumbs[i].id}'),
                onPressed: i == crumbs.length - 1
                    ? null
                    : () => context.go('/spaces/${crumbs[i].id}'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  crumbs[i].name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: i == crumbs.length - 1
                        ? colors.onSurfaceVariant
                        : colors.primary,
                  ),
                ),
              ),
            ],
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

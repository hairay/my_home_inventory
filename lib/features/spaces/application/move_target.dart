import 'package:my_home_inventory/core/database/app_database.dart';

/// 搬移／刪除位置選擇器的候選項目：節點＋其根到節點的麵包屑
/// （由 `moveTargetsProvider` 以 `listMoveTargets` + `getBreadcrumb` 組成）。
final class MoveTarget {
  final Node node;
  final String breadcrumb;

  const MoveTarget({required this.node, required this.breadcrumb});
}

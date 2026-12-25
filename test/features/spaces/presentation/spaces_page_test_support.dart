import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/spaces/domain/node_repository.dart';

/// 切換到底部第 2 個分頁（空間與容器總覽）。
Future<void> openSpacesTab(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('shell_tab_1')));
  await tester.pumpAndSettle();
}

/// 建立單一空間（建立時間不影響斷言，用預設 SystemClock）。
Future<Node> seedSpace(AppDatabase db, String name) {
  return DriftNodeRepository(db).createSpace(name, TemplateType.custom);
}

/// 建立含物品的場景：空間A（客廳）→ 置物櫃 → 2 件物品；另有空間B（書房）。
typedef Seeded = ({Node spaceA, Node spaceB, Node box, Item i1, Item i2});

Future<Seeded> seedSpacesWithItems(AppDatabase db) async {
  final DriftNodeRepository repo = DriftNodeRepository(db);
  final DriftItemRepository items = DriftItemRepository(db);
  final Node spaceA = await repo.createSpace('客廳', TemplateType.custom);
  final Node spaceB = await repo.createSpace('書房', TemplateType.custom);
  final Node box = await repo.createContainer(
    spaceA.id,
    '置物櫃',
    TemplateType.custom,
  );
  final Item i1 = await items.createItem(nodeId: box.id, name: '相簿');
  final Item i2 = await items.createItem(nodeId: box.id, name: '遙控器');
  return (spaceA: spaceA, spaceB: spaceB, box: box, i1: i1, i2: i2);
}

/// 開啟空間A 卡片的右上選單並點「刪除」。
Future<void> openDeleteDialog(WidgetTester tester, Node space) async {
  await tester.tap(find.byKey(Key('space_card_menu_${space.id}')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('刪除'));
  await tester.pumpAndSettle();
}

/// 讓 SnackBar 的 4 秒自動關閉 timer 在測試結束前觸發並播完退場動畫，
/// 避免「timer still pending」造成測試失敗。
Future<void> flushSnackBarTimer(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

/// 假 repository：所有能力轉發給真實 repository，但 [renameNode] 一律
/// 拋出 [InvalidMoveException]，供驗證「動作失敗 → SnackBar」路徑。
final class RenameFailingNodeRepository implements NodeRepository {
  RenameFailingNodeRepository(this._inner);

  final NodeRepository _inner;

  @override
  Future<Node> createSpace(
    String name,
    TemplateType templateType, {
    String? iconName,
    String? colorHex,
  }) => _inner.createSpace(
    name,
    templateType,
    iconName: iconName,
    colorHex: colorHex,
  );

  @override
  Future<Node> createContainer(
    String parentId,
    String name,
    TemplateType templateType, {
    int sortOrder = 0,
    String? iconName,
    String? colorHex,
  }) => _inner.createContainer(
    parentId,
    name,
    templateType,
    sortOrder: sortOrder,
    iconName: iconName,
    colorHex: colorHex,
  );

  @override
  Future<Node?> getNode(String id) => _inner.getNode(id);

  @override
  Future<List<Node>> listActiveChildren(String? parentId) =>
      _inner.listActiveChildren(parentId);

  @override
  Stream<List<Node>> watchSpaces() => _inner.watchSpaces();

  @override
  Stream<List<Node>> watchActiveChildren(String? parentId) =>
      _inner.watchActiveChildren(parentId);

  @override
  Stream<Node?> watchNode(String id) => _inner.watchNode(id);

  @override
  Future<void> moveNode(String nodeId, String? newParentId) =>
      _inner.moveNode(nodeId, newParentId);

  @override
  Future<void> renameNode(String nodeId, String name) async {
    throw const InvalidMoveException('測試用：改名被拒絕');
  }

  @override
  Stream<int> watchSubtreeItemCount(String nodeId) =>
      _inner.watchSubtreeItemCount(nodeId);

  @override
  Future<List<Node>> listMoveTargets(String nodeId) =>
      _inner.listMoveTargets(nodeId);

  @override
  Future<String> getBreadcrumb(String nodeId) => _inner.getBreadcrumb(nodeId);

  @override
  Future<List<Node>> getAncestors(String nodeId) => _inner.getAncestors(nodeId);

  @override
  Future<int> moveItemsAway({
    required String fromNodeId,
    required String toNodeId,
  }) => _inner.moveItemsAway(fromNodeId: fromNodeId, toNodeId: toNodeId);
}

/// 假 repository：所有能力轉發給真實 repository，但 [moveItemsAway] 一律
/// 拋出 [InvalidMoveException]，供驗證「搬出物品失敗 → 不刪除且顯示
/// 失敗 SnackBar」路徑。
final class MoveAwayFailingNodeRepository implements NodeRepository {
  MoveAwayFailingNodeRepository(this._inner);

  final NodeRepository _inner;

  @override
  Future<Node> createSpace(
    String name,
    TemplateType templateType, {
    String? iconName,
    String? colorHex,
  }) => _inner.createSpace(
    name,
    templateType,
    iconName: iconName,
    colorHex: colorHex,
  );

  @override
  Future<Node> createContainer(
    String parentId,
    String name,
    TemplateType templateType, {
    int sortOrder = 0,
    String? iconName,
    String? colorHex,
  }) => _inner.createContainer(
    parentId,
    name,
    templateType,
    sortOrder: sortOrder,
    iconName: iconName,
    colorHex: colorHex,
  );

  @override
  Future<Node?> getNode(String id) => _inner.getNode(id);

  @override
  Future<List<Node>> listActiveChildren(String? parentId) =>
      _inner.listActiveChildren(parentId);

  @override
  Stream<List<Node>> watchSpaces() => _inner.watchSpaces();

  @override
  Stream<List<Node>> watchActiveChildren(String? parentId) =>
      _inner.watchActiveChildren(parentId);

  @override
  Stream<Node?> watchNode(String id) => _inner.watchNode(id);

  @override
  Future<void> moveNode(String nodeId, String? newParentId) =>
      _inner.moveNode(nodeId, newParentId);

  @override
  Future<void> renameNode(String nodeId, String name) =>
      _inner.renameNode(nodeId, name);

  @override
  Stream<int> watchSubtreeItemCount(String nodeId) =>
      _inner.watchSubtreeItemCount(nodeId);

  @override
  Future<List<Node>> listMoveTargets(String nodeId) =>
      _inner.listMoveTargets(nodeId);

  @override
  Future<String> getBreadcrumb(String nodeId) => _inner.getBreadcrumb(nodeId);

  @override
  Future<List<Node>> getAncestors(String nodeId) => _inner.getAncestors(nodeId);

  @override
  Future<int> moveItemsAway({
    required String fromNodeId,
    required String toNodeId,
  }) async {
    throw const InvalidMoveException('測試用：搬出物品被拒絕');
  }
}

/// 假 repository：watchSpaces 永遠失敗，供驗證載入失敗狀態。
final class BrokenSpacesRepository implements NodeRepository {
  Never _unsupported() => throw StateError('測試假實作未提供此能力');

  @override
  Never createSpace(
    String name,
    TemplateType templateType, {
    String? iconName,
    String? colorHex,
  }) => _unsupported();

  @override
  Never createContainer(
    String parentId,
    String name,
    TemplateType templateType, {
    int sortOrder = 0,
    String? iconName,
    String? colorHex,
  }) => _unsupported();

  @override
  Never getNode(String id) => _unsupported();

  @override
  Never listActiveChildren(String? parentId) => _unsupported();

  @override
  Stream<List<Node>> watchSpaces() =>
      Stream<List<Node>>.error(StateError('測試用：載入空間失敗'));

  @override
  Never watchActiveChildren(String? parentId) => _unsupported();

  @override
  Never watchNode(String id) => _unsupported();

  @override
  Never moveNode(String nodeId, String? newParentId) => _unsupported();

  @override
  Never renameNode(String nodeId, String name) => _unsupported();

  @override
  Never watchSubtreeItemCount(String nodeId) => _unsupported();

  @override
  Never listMoveTargets(String nodeId) => _unsupported();

  @override
  Never getBreadcrumb(String nodeId) => _unsupported();

  @override
  Never getAncestors(String nodeId) => _unsupported();

  @override
  Never moveItemsAway({required String fromNodeId, required String toNodeId}) =>
      _unsupported();
}

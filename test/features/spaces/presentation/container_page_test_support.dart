import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';

/// 容器內容頁 Widget 測試共用的種子資料與導航 helper。
///
/// 種子皆使用預設 SystemClock（時間不影響斷言）；「今天」由 pumpApp 的
/// `kPumpAppDefaultTime`（2026-01-15）注入，到期日種子皆相對該日設計。

/// 建立單一空間。
Future<Node> seedSpace(AppDatabase db, String name) {
  return DriftNodeRepository(db).createSpace(name, TemplateType.custom);
}

/// 切換到底部第 2 個分頁（空間總覽）。
Future<void> openSpacesTab(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('shell_tab_1')));
  await tester.pumpAndSettle();
}

/// 從空間總覽點空間卡片，進入 [space] 的容器內容頁（須先呼叫
/// openSpacesTab）。
Future<void> openSpacePage(WidgetTester tester, Node space) async {
  await tester.tap(find.byKey(Key('space_card_${space.id}')));
  await tester.pumpAndSettle();
}

/// 從空間（或上層容器）頁點子容器籤條，進入 [container] 的容器內容頁。
Future<void> openContainerPage(WidgetTester tester, Node container) async {
  await tester.tap(find.byKey(Key('container_chip_${container.id}')));
  await tester.pumpAndSettle();
}

/// 場景：空間「客廳」→ 容器「置物櫃」。
typedef SeededContainer = ({Node space, Node box});

Future<SeededContainer> seedSpaceWithContainer(AppDatabase db) async {
  final DriftNodeRepository nodes = DriftNodeRepository(db);
  final Node space = await nodes.createSpace('客廳', TemplateType.custom);
  final Node box = await nodes.createContainer(
    space.id,
    '置物櫃',
    TemplateType.custom,
  );
  return (space: space, box: box);
}

/// 場景：空間「客廳」→ 容器A「置物櫃」→ 容器B「內盒」；另有空間「書房」。
typedef SeededNesting = ({Node space, Node box, Node inner, Node otherSpace});

Future<SeededNesting> seedNestedContainers(AppDatabase db) async {
  final DriftNodeRepository nodes = DriftNodeRepository(db);
  final Node space = await nodes.createSpace('客廳', TemplateType.custom);
  final Node box = await nodes.createContainer(
    space.id,
    '置物櫃',
    TemplateType.custom,
  );
  final Node inner = await nodes.createContainer(
    box.id,
    '內盒',
    TemplateType.custom,
  );
  final Node otherSpace = await nodes.createSpace('書房', TemplateType.custom);
  return (space: space, box: box, inner: inner, otherSpace: otherSpace);
}

/// 場景：容器內物品「鮮奶」（L1 快到期 qty 2、L2 有效 qty 3）與
/// 「餅乾」（無任何批次）。
///
/// L1 到期日為 2026-01-18（今天 + 3 天 → expiringSoon、FEFO 最早）；
/// L2 為 2026-12-31（fresh、最晚到期）。
typedef SeededItems = ({
  Node space,
  Node box,
  Item milk,
  ItemLot milkL1,
  ItemLot milkL2,
  Item cookie,
});

Future<SeededItems> seedItemsWithLots(AppDatabase db) async {
  final DriftNodeRepository nodes = DriftNodeRepository(db);
  final Node space = await nodes.createSpace('客廳', TemplateType.custom);
  final Node box = await nodes.createContainer(
    space.id,
    '置物櫃',
    TemplateType.custom,
  );
  final DriftItemRepository items = DriftItemRepository(db);
  final Item milk = await items.createItem(nodeId: box.id, name: '鮮奶');
  final ItemLot milkL1 = await items.addLot(
    milk.id,
    quantity: 2,
    expiryDate: DateTime.utc(2026, 1, 18),
  );
  final ItemLot milkL2 = await items.addLot(
    milk.id,
    quantity: 3,
    expiryDate: DateTime.utc(2026, 12, 31),
  );
  final Item cookie = await items.createItem(nodeId: box.id, name: '餅乾');
  return (
    space: space,
    box: box,
    milk: milk,
    milkL1: milkL1,
    milkL2: milkL2,
    cookie: cookie,
  );
}

/// 讓 SnackBar 的自動關閉 timer 在測試結束前觸發並播完退場動畫，避免
/// 「timer still pending」造成測試失敗。Undo／尚無批次 SnackBar 為 5 秒
/// （M2），故推進 6 秒。
Future<void> flushSnackBarTimer(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
  await tester.pumpAndSettle();
}

import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/settings/data/csv_inventory_service.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/items/domain/item_merge_service.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/tags/data/drift_tag_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/test_database.dart';

final DateTime _t0 = DateTime.utc(2026, 12, 26, 8, 0);

void main() {
  late AppDatabase db;
  late DriftNodeRepository nodes;
  late DriftItemRepository items;
  late DriftTagRepository tags;
  late String fridgeId;

  setUp(() async {
    db = createTestDatabase();
    nodes = DriftNodeRepository(db, clock: FixedClock(_t0));
    items = DriftItemRepository(db, clock: FixedClock(_t0));
    tags = DriftTagRepository(db, clock: FixedClock(_t0));
    fridgeId = (await nodes.createSpace('冰箱', TemplateType.fridge)).id;
  });

  tearDown(() async {
    await db.close();
  });

  group('CsvInventoryService', () {
    test(
      'exportToCsv quotes commas/quotes and previewImport validates rows',
      () async {
        final csvService = CsvInventoryService(clock: FixedClock(_t0));
        final milk = await items.createItem(
          nodeId: fridgeId,
          name: '鮮奶, "特濃"',
          barcode: '4710088412345',
          unit: '瓶',
          minQuantity: 1,
          notes: '冷藏保存',
        );
        await items.addLot(
          milk.id,
          quantity: 2,
          expiryDate: DateTime.utc(2027, 1, 5),
        );

        final exported = await csvService.exportToCsv(db);
        expect(exported, contains('"鮮奶, ""特濃"""'));
        expect(exported, contains('2027-01-05'));

        final preview = csvService.previewImport(exported);
        expect(preview.errors, isEmpty);
        expect(preview.validRows, hasLength(1));
        expect(preview.validRows.single.name, '鮮奶, "特濃"');
        expect(preview.validRows.single.quantity, 2.0);
      },
    );

    test(
      'importCsv imports valid rows and reports invalid rows cleanly',
      () async {
        final csvService = CsvInventoryService(clock: FixedClock(_t0));
        const input =
            'name,quantity,expiry_date,min_quantity\n'
            '雞蛋,10,2027-01-10,2\n'
            ',5,2027-01-10,1\n'
            '牛奶,-1,2027-01-10,1\n'
            '優格,2,2027/01/10,1\n';

        final result = await csvService.importCsv(
          db,
          csvContent: input,
          defaultNodeId: fridgeId,
        );

        expect(result.importedCount, 1);
        expect(result.errors, hasLength(3));
        expect(result.errors.map((e) => e.rowNumber), <int>[3, 4, 5]);
        final active = await items.watchItemsInNode(fridgeId).first;
        expect(active.map((e) => e.name), <String>['雞蛋']);
        expect(await items.totalQuantity(active.single.id), 10.0);
      },
    );
  });

  group('mergeDuplicateItems', () {
    test(
      'moves lots and tags, soft-deletes duplicate, writes MERGE log',
      () async {
        final keep = await items.createItem(nodeId: fridgeId, name: '全脂鮮乳');
        final dup = await items.createItem(nodeId: fridgeId, name: '鮮乳(重複)');
        await items.addLot(keep.id, quantity: 1);
        await items.addLot(dup.id, quantity: 3);

        final dairyTag = await tags.findOrCreateTag('乳製品');
        await tags.attachTag(dup.id, dairyTag.id);

        final result = await mergeDuplicateItems(
          db,
          keepItemId: keep.id,
          mergeItemId: dup.id,
          clock: FixedClock(_t0),
        );

        expect(result.movedLotCount, 1);
        expect(await items.totalQuantity(keep.id), 4.0);
        expect(await items.getItem(dup.id), isNull);

        final keepTags = await tags.watchTagsOfItem(keep.id).first;
        expect(keepTags.map((t) => t.name), <String>['乳製品']);

        final logs = await items.watchLogs(keep.id).first;
        expect(logs.any((l) => l.actionType == 'MERGE'), isTrue);
      },
    );
  });
}

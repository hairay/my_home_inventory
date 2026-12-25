import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/search/data/drift_search_repository.dart';
import 'package:my_home_inventory/features/search/domain/item_filter.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/test_database.dart';

final DateTime _t1 = DateTime.utc(2026, 1, 15, 8, 30);

Future<void> _insertSpace(
  AppDatabase db,
  String id,
  String name, {
  String parentId = '',
}) async {
  await db.customStatement(
    'INSERT INTO nodes (id, parent_id, name, node_type, template_type, material_path, updated_at)'
    " VALUES (?, ?, ?, ?, 'CUSTOM', ?, 1000)",
    [
      id,
      parentId.isEmpty ? null : parentId,
      name,
      parentId.isEmpty ? 'SPACE' : 'CONTAINER',
      parentId.isEmpty ? '/$id/' : '/$parentId/$id/',
    ],
  );
}

Future<void> _insertItem(
  AppDatabase db,
  String id,
  String nodeId,
  String name, {
  String? notes,
}) async {
  await db.customStatement(
    'INSERT INTO items (id, node_id, name, notes, updated_at)'
    ' VALUES (?, ?, ?, ?, 1000)',
    [id, nodeId, name, notes],
  );
}

void main() {
  group('TC-FTS-01：容器改名後 FTS 立即反映新位置名稱', () {
    test('renameNode 不手動 rebuild：新名稱（FTS 路由）命中、舊名稱（LIKE 路由）查無', () async {
      final db = createTestDatabase();
      final nodes = DriftNodeRepository(db, clock: FixedClock(_t1));
      final search = DriftSearchRepository(db);
      final study = await nodes.createSpace('書房', TemplateType.bookshelf);
      await _insertItem(db, 'i1', study.id, '相簿');
      await rebuildItemsFts(db);

      // 改名前：新名稱查無。
      expect(await search.search('主臥書桌'), isEmpty);

      await nodes.renameNode(study.id, '主臥書桌');

      // 改名後：不重建索引即可命中（FTS 路由，4 字）。
      final hits = await search.search('主臥書桌');
      expect(hits, hasLength(1));
      expect(hits.single.itemId, 'i1');
      expect(hits.single.nodeId, study.id);
      expect(hits.single.locationPath, '主臥書桌');

      // 舊名稱（LIKE 路由，2 字）查無。
      expect(await search.search('書房'), isEmpty);
    });
  });

  group('TC-FTS-02：短查詢走 LIKE、3 字查詢走 FTS', () {
    test('「護照」與「護」以 LIKE 命中品名，「防水袋」以 FTS 命中 notes', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertSpace(db, 's1', '客廳');
      await _insertItem(db, 'i1', 's1', '中華民國護照');
      await _insertItem(db, 'i2', 's1', '相簿', notes: '收納於防水袋內');
      await rebuildItemsFts(db);

      // 2 字 → LIKE 路由。
      final passport = await search.search('護照');
      expect(passport, hasLength(1));
      expect(passport.single.itemId, 'i1');
      expect(passport.single.locationPath, '客廳');

      // 1 字 → LIKE 路由。
      final single = await search.search('護');
      expect(single, hasLength(1));
      expect(single.single.itemId, 'i1');

      // 3 字 → FTS 路由，命中 notes 欄位。
      final notesHit = await search.search('防水袋');
      expect(notesHit, hasLength(1));
      expect(notesHit.single.itemId, 'i2');
    });
  });

  group('TC-FTS-03：rebuildItemsFts 重建衍生索引', () {
    test('手動清空 items_fts 後搜尋為 0，重建後筆數與作用中 item 一致', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertSpace(db, 's1', '客廳');
      await _insertItem(db, 'i1', 's1', '收納盒A');
      await _insertItem(db, 'i2', 's1', '收納盒B');
      await _insertItem(db, 'i3', 's1', '收納盒C');
      await _insertItem(db, 'i4', 's1', '收納盒X');
      await db.customStatement(
        "UPDATE items SET deleted_at = 2000 WHERE id = 'i4'",
      );
      await rebuildItemsFts(db);

      // 模擬索引損毀：清空 FTS。
      await db.customStatement('DELETE FROM items_fts');
      expect(await search.search('收納盒'), isEmpty);

      await search.rebuildItemsFts();

      final hits = await search.search('收納盒');
      expect(hits, hasLength(3));
      expect(hits.map((hit) => hit.name), isNot(contains('收納盒X')));
      expect(hits.map((hit) => hit.itemId).toSet(), {'i1', 'i2', 'i3'});
      final countRow = await db
          .customSelect('SELECT COUNT(*) AS n FROM items_fts')
          .getSingle();
      expect(countRow.read<int>('n'), 3);
    });
  });

  group('路由與跳脫邊界', () {
    test('查詢含雙引號（護"照）不拋例外，且不會錯誤命中', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertSpace(db, 's1', '客廳');
      await _insertItem(db, 'i1', 's1', '護照');
      await rebuildItemsFts(db);

      // 3 個 runes → FTS 路由；帶引號的 phrase 不會命中純「護照」。
      final hits = await search.search('護"照');
      expect(hits, isEmpty);
    });

    test("search('_') 不會因萬用字元回傳全部；名稱含底線的 item 仍可命中", () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertSpace(db, 's1', '客廳');
      await _insertItem(db, 'i1', 's1', '備用電池');
      await _insertItem(db, 'i2', 's1', '旅行_收納袋');
      await rebuildItemsFts(db);

      final hits = await search.search('_');
      expect(hits, hasLength(1));
      expect(hits.single.itemId, 'i2');
    });

    test('軟刪除節點下的 item 不出現在 LIKE 路由結果', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertSpace(db, 's1', '客廳');
      await _insertSpace(db, 'c1', '玄關櫃', parentId: 's1');
      await _insertItem(db, 'i1', 'c1', '備用鑰匙');
      await rebuildItemsFts(db);

      // 只軟刪除節點，item 本身仍為作用中：JOIN 過濾使其不可見。
      await db.customStatement(
        "UPDATE nodes SET deleted_at = 2000 WHERE id = 'c1'",
      );

      final hits = await search.search('備用');
      expect(hits, isEmpty);
    });

    test('FTS5 運算子字串（NEAR(、AND、^、:、*）不拋例外，僅命中字面含該文字的品項', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertSpace(db, 's1', '客廳');
      // i1 的名稱真的含有 'NEAR(' 字面文字；i2 為對照組。
      await _insertItem(db, 'i1', 's1', 'NEAR(露營燈');
      await _insertItem(db, 'i2', 's1', '一般手電筒');
      await rebuildItemsFts(db);

      // 5 runes → FTS 路由；未跳脫的話 'NEAR(' 會是 FTS5 語法錯誤。
      final nearHits = await search.search('NEAR(');
      expect(nearHits, hasLength(1));
      expect(nearHits.single.itemId, 'i1');

      // 皆為 3 runes 以上、含 FTS5 運算子的字串：不拋例外且無字面命中。
      expect(await search.search(':^*'), isEmpty);
      expect(await search.search('AND *^'), isEmpty);
      expect(await search.search('a:*b'), isEmpty);
    });

    test('150 筆符合 item 時結果上限 100', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertSpace(db, 's1', '客廳');
      for (var index = 1; index <= 150; index++) {
        await _insertItem(
          db,
          'bulk-$index',
          's1',
          '批次商品${index.toString().padLeft(3, '0')}',
        );
      }
      await rebuildItemsFts(db);

      // 2 字查詢走 LIKE 路由；LIMIT 100 生效。
      final hits = await search.search('批次');
      expect(hits, hasLength(100));
    });

    test('空查詢與純空白回傳空結果', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertSpace(db, 's1', '客廳');
      await _insertItem(db, 'i1', 's1', '護照');
      await rebuildItemsFts(db);

      expect(await search.search(''), isEmpty);
      expect(await search.search('   '), isEmpty);
    });
  });

  group('三路由去重（items_fts 殘留同一 item_id 的重複列）', () {
    test('插入重複 items_fts 列後，LIKE／FTS／無查詢三路由同一 item 只出現一次', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertSpace(db, 's1', '客廳');
      await _insertItem(db, 'i1', 's1', '護照套');
      await rebuildItemsFts(db);
      // 模擬索引殘留：手動插入同一 item_id 的第二列，且 location_path
      // 不同——LIKE 路由的 SELECT DISTINCT 無法摺疊此兩列（值不同），
      // 無查詢路由亦無 DISTINCT；keep-first 去重於 _rowsToHits 一處涵蓋。
      await db.customStatement(
        "INSERT INTO items_fts (item_id, name, notes, tag_names, location_path)"
        " VALUES ('i1', '護照套', '', '', '舊位置 / 已改名')",
      );

      // LIKE 路由（2 字）：兩列 FTS 殘留皆帶出同一 item，去重後 1 筆。
      final likeHits = await search.search('護照');
      expect(likeHits, hasLength(1));
      expect(likeHits.single.itemId, 'i1');

      // FTS 路由（3 runes）：兩列皆 MATCH 命中，基底 GROUP BY 已去重，
      // keep-first 為保險。
      final ftsHits = await search.search('護照套');
      expect(ftsHits, hasLength(1));
      expect(ftsHits.single.itemId, 'i1');

      // 無查詢路由（純篩選）。
      final allHits = await search.searchWithFilter(
        '',
        const ItemFilter(),
        now: DateTime.utc(2026, 1, 15),
      );
      expect(allHits, hasLength(1));
      expect(allHits.single.itemId, 'i1');
    });
  });
}

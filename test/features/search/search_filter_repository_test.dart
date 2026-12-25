import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/search/data/drift_search_repository.dart';
import 'package:my_home_inventory/features/search/domain/item_filter.dart';
import 'package:my_home_inventory/features/search/domain/search_hit.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/tags/data/drift_tag_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/stream_watcher.dart';
import '../../helpers/test_database.dart';

/// 固定「今天」＝ 2026-01-15（UTC）。
final DateTime _now = DateTime.utc(2026, 1, 15, 8, 30);
const String _todayIso = '2026-01-15';

Set<String> _ids(List<SearchHit> hits) =>
    hits.map((SearchHit hit) => hit.itemId).toSet();

Future<void> _insertNode(
  AppDatabase db, {
  required String id,
  required String name,
  String? parentId,
}) async {
  await db.customStatement(
    'INSERT INTO nodes (id, parent_id, name, node_type, template_type, '
    'material_path, updated_at) VALUES (?, ?, ?, ?, ?, ?, 1000)',
    <Object?>[
      id,
      parentId,
      name,
      parentId == null ? 'SPACE' : 'CONTAINER',
      'CUSTOM',
      parentId == null ? '/$id/' : '/$parentId/$id/',
    ],
  );
}

Future<void> _insertItem(
  AppDatabase db,
  String id,
  String nodeId,
  String name, {
  double? minQuantity,
  int? remindDaysBefore,
  String? notes,
}) async {
  await db.customStatement(
    'INSERT INTO items (id, node_id, name, notes, min_quantity, '
    'remind_days_before, updated_at) VALUES (?, ?, ?, ?, ?, ?, 1000)',
    <Object?>[id, nodeId, name, notes, minQuantity, remindDaysBefore],
  );
}

Future<void> _insertLot(
  AppDatabase db,
  String id,
  String itemId,
  double quantity,
  String? expiryDate,
) async {
  await db.customStatement(
    'INSERT INTO item_lots (id, item_id, quantity, expiry_date, updated_at) '
    'VALUES (?, ?, ?, ?, 1000)',
    <Object?>[id, itemId, quantity, expiryDate],
  );
}

Future<void> _insertTag(AppDatabase db, String id, String name) async {
  await db.customStatement(
    'INSERT INTO tags (id, name, updated_at) VALUES (?, ?, 1000)',
    <Object?>[id, name],
  );
}

/// [deletedAt] 非 null 時寫入已軟刪除的連結（驗證 any-of 只計作用中連結）。
Future<void> _attachTag(
  AppDatabase db,
  String itemId,
  String tagId, {
  int? deletedAt,
}) async {
  await db.customStatement(
    'INSERT INTO item_tags (item_id, tag_id, updated_at, deleted_at) '
    'VALUES (?, ?, 1000, ?)',
    <Object?>[itemId, tagId, deletedAt],
  );
}

Future<void> _softDeleteItem(AppDatabase db, String id) async {
  await db.customStatement(
    'UPDATE items SET deleted_at = 2000 WHERE id = ?',
    <Object?>[id],
  );
}

Future<void> _softDeleteNode(AppDatabase db, String id) async {
  await db.customStatement(
    'UPDATE nodes SET deleted_at = 2000 WHERE id = ?',
    <Object?>[id],
  );
}

void main() {
  group('位置篩選（子樹，material_path 前綴）', () {
    test('FTS 路由（3 字）＋位置篩選只回該節點子樹（含子容器內物品）', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      await _insertNode(db, id: 'c1', name: '冰箱', parentId: 's1');
      await _insertNode(db, id: 's2', name: '書房');
      await _insertItem(db, 'i1', 's1', '客廳收納箱A');
      await _insertItem(db, 'i2', 's2', '書房收納箱B');
      await _insertItem(db, 'i3', 'c1', '冰箱收納箱C');
      await rebuildItemsFts(db);

      // 客廳子樹（含冰箱 c1 內的 i3）。
      final s1Hits = await search.searchWithFilter(
        '收納箱',
        const ItemFilter(locationNodeId: 's1'),
        now: _now,
      );
      expect(_ids(s1Hits), <String>{'i1', 'i3'});

      // 冰箱子樹只含 i3。
      final c1Hits = await search.searchWithFilter(
        '收納箱',
        const ItemFilter(locationNodeId: 'c1'),
        now: _now,
      );
      expect(_ids(c1Hits), <String>{'i3'});

      // 書房子樹只含 i2。
      final s2Hits = await search.searchWithFilter(
        '收納箱',
        const ItemFilter(locationNodeId: 's2'),
        now: _now,
      );
      expect(_ids(s2Hits), <String>{'i2'});
    });

    test('LIKE 路由（2 字）＋位置篩選同樣生效', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      await _insertNode(db, id: 's2', name: '書房');
      await _insertItem(db, 'i1', 's1', '護照夾');
      await _insertItem(db, 'i2', 's2', '護照套');
      await rebuildItemsFts(db);

      final hits = await search.searchWithFilter(
        '護照',
        const ItemFilter(locationNodeId: 's2'),
        now: _now,
      );
      expect(_ids(hits), <String>{'i2'});
    });

    test('位置節點不存在或已軟刪除 → 空結果', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      await _insertItem(db, 'i1', 's1', '客廳收納箱');
      await rebuildItemsFts(db);

      expect(
        await search.searchWithFilter(
          '收納箱',
          const ItemFilter(locationNodeId: 'missing'),
          now: _now,
        ),
        isEmpty,
      );

      await _softDeleteNode(db, 's1');
      expect(
        await search.searchWithFilter(
          '收納箱',
          const ItemFilter(locationNodeId: 's1'),
          now: _now,
        ),
        isEmpty,
      );
    });
  });

  group('到期篩選', () {
    test('LIKE 路由（2 字）＋已過期／快到期各回正確子集', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      // 預設提醒門檻 3 天：2026-01-17 在今天＋2 → 快到期。
      await _insertItem(db, 'i_exp', 's1', '護照夾');
      await _insertLot(db, 'l1', 'i_exp', 1, '2026-01-10');
      await _insertItem(db, 'i_soon', 's1', '護照套');
      await _insertLot(db, 'l2', 'i_soon', 1, '2026-01-17');
      await _insertItem(db, 'i_far', 's1', '護照盒');
      await _insertLot(db, 'l3', 'i_far', 1, '2026-06-01');
      await rebuildItemsFts(db);

      final expired = await search.searchWithFilter(
        '護照',
        const ItemFilter(expiry: ExpiryFilter.expired),
        now: _now,
      );
      expect(_ids(expired), <String>{'i_exp'});

      final expiringSoon = await search.searchWithFilter(
        '護照',
        const ItemFilter(expiry: ExpiryFilter.expiringSoon),
        now: _now,
      );
      expect(_ids(expiringSoon), <String>{'i_soon'});

      // 不篩選（any）→ 三筆皆回，依名稱排序。
      final any = await search.searchWithFilter(
        '護照',
        const ItemFilter(),
        now: _now,
      );
      expect(any.map((SearchHit hit) => hit.name).toList(), <String>[
        '護照夾',
        '護照套',
        '護照盒',
      ]);
    });

    test('「快到期」以物品自訂提醒天數優先、未設定用預設 3 天（SQLite 日期運算邊界）', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');

      // 預設門檻 3 天（remind_days_before = NULL）。
      await _insertItem(db, 'd_def_in', 's1', '預設含上界'); // 今天+3 → 含。
      await _insertLot(db, 'l1', 'd_def_in', 1, '2026-01-18');
      await _insertItem(db, 'd_def_out', 's1', '預設超出'); // 今天+4 → 排除。
      await _insertLot(db, 'l2', 'd_def_out', 1, '2026-01-19');

      // 「今天到期」屬快到期、不屬已過期（含端點）。
      await _insertItem(db, 'd_today', 's1', '今天到期');
      await _insertLot(db, 'l3', 'd_today', 1, _todayIso);
      await _insertItem(db, 'd_yesterday', 's1', '昨天到期');
      await _insertLot(db, 'l4', 'd_yesterday', 1, '2026-01-14');

      // 自訂門檻 7 天：今天+7 → 含、今天+8 → 排除。
      await _insertItem(db, 'd_c7_in', 's1', '自訂七天上界', remindDaysBefore: 7);
      await _insertLot(db, 'l5', 'd_c7_in', 1, '2026-01-22');
      await _insertItem(db, 'd_c7_out', 's1', '自訂七天超出', remindDaysBefore: 7);
      await _insertLot(db, 'l6', 'd_c7_out', 1, '2026-01-23');

      // 自訂門檻 1 天：今天+1 → 含、今天+2 → 排除（證明非固定 +3）。
      await _insertItem(db, 'd_c1_in', 's1', '自訂一天上界', remindDaysBefore: 1);
      await _insertLot(db, 'l7', 'd_c1_in', 1, '2026-01-16');
      await _insertItem(db, 'd_c1_out', 's1', '自訂一天超出', remindDaysBefore: 1);
      await _insertLot(db, 'l8', 'd_c1_out', 1, '2026-01-17');

      await rebuildItemsFts(db);

      final soon = await search.searchWithFilter(
        '',
        const ItemFilter(expiry: ExpiryFilter.expiringSoon),
        now: _now,
      );
      expect(_ids(soon), <String>{'d_def_in', 'd_today', 'd_c7_in', 'd_c1_in'});

      final expired = await search.searchWithFilter(
        '',
        const ItemFilter(expiry: ExpiryFilter.expired),
        now: _now,
      );
      expect(_ids(expired), <String>{'d_yesterday'});
    });

    test('無到期日的物品在已過期／快到期篩選下被排除', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      await _insertItem(db, 'i_nodate', 's1', '無到期日物品');
      await _insertLot(db, 'l1', 'i_nodate', 3, null);
      await rebuildItemsFts(db);

      expect(
        await search.searchWithFilter(
          '',
          const ItemFilter(expiry: ExpiryFilter.expired),
          now: _now,
        ),
        isEmpty,
      );
      expect(
        await search.searchWithFilter(
          '',
          const ItemFilter(expiry: ExpiryFilter.expiringSoon),
          now: _now,
        ),
        isEmpty,
      );

      // 對照：不篩選時仍在基底內。
      final all = await search.searchWithFilter(
        '',
        const ItemFilter(),
        now: _now,
      );
      expect(_ids(all), <String>{'i_nodate'});
    });
  });

  group('低庫存篩選', () {
    test('無查詢＋低庫存 → 僅 min_quantity 非 null 且總量 ≤ 門檻的物品', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');

      // 門檻 5、總量 2 → 低庫存。
      await _insertItem(db, 'i_low', 's1', '低庫存物品', minQuantity: 5);
      await _insertLot(db, 'l1', 'i_low', 2, null);
      // 門檻 5、總量 8 → 庫存充足。
      await _insertItem(db, 'i_enough', 's1', '庫存充足物品', minQuantity: 5);
      await _insertLot(db, 'l2', 'i_enough', 3, null);
      await _insertLot(db, 'l3', 'i_enough', 5, null);
      // 無門檻 → 不屬低庫存。
      await _insertItem(db, 'i_nomin', 's1', '無門檻物品');
      await _insertLot(db, 'l4', 'i_nomin', 8, null);
      // 門檻 3、無批次（總量 0）→ 低庫存。
      await _insertItem(db, 'i_nolots', 's1', '無批次物品', minQuantity: 3);
      await rebuildItemsFts(db);

      final hits = await search.searchWithFilter(
        '',
        const ItemFilter(lowStockOnly: true),
        now: _now,
      );
      expect(_ids(hits), <String>{'i_low', 'i_nolots'});
    });
  });

  group('標籤篩選（any-of）', () {
    test('任一符合即回傳；軟刪除的連結與標籤不計入', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      await _insertItem(db, 'i_food', 's1', '食物物品');
      await _insertItem(db, 'i_book', 's1', '書本物品');
      await _insertItem(db, 'i_both', 's1', '雙標籤物品');
      await _insertItem(db, 'i_none', 's1', '無標籤物品');
      await _insertTag(db, 't_food', '食物');
      await _insertTag(db, 't_book', '書');
      await _insertTag(db, 't_old', '舊標籤');
      await _insertTag(db, 't_dead', '死標籤');
      await _attachTag(db, 'i_food', 't_food');
      await _attachTag(db, 'i_book', 't_book');
      await _attachTag(db, 'i_both', 't_food');
      await _attachTag(db, 'i_both', 't_book');
      // i_none 帶有已軟刪除的 t_old 連結，以及連到已軟刪除標籤 t_dead 的
      // 作用中連結——兩者皆不應使 i_none 命中。
      await _attachTag(db, 'i_none', 't_old', deletedAt: 2000);
      await _attachTag(db, 'i_none', 't_dead');
      await db.customStatement(
        "UPDATE tags SET deleted_at = 2000 WHERE id = 't_dead'",
      );
      await rebuildItemsFts(db);

      final anyOfBoth = await search.searchWithFilter(
        '',
        const ItemFilter(tagIds: <String>{'t_food', 't_book'}),
        now: _now,
      );
      expect(_ids(anyOfBoth), <String>{'i_food', 'i_book', 'i_both'});

      final onlyBook = await search.searchWithFilter(
        '',
        const ItemFilter(tagIds: <String>{'t_book'}),
        now: _now,
      );
      expect(_ids(onlyBook), <String>{'i_book', 'i_both'});

      // 軟刪除連結／標籤不算 any-of 命中。
      expect(
        await search.searchWithFilter(
          '',
          const ItemFilter(tagIds: <String>{'t_old'}),
          now: _now,
        ),
        isEmpty,
      );
      expect(
        await search.searchWithFilter(
          '',
          const ItemFilter(tagIds: <String>{'t_dead'}),
          now: _now,
        ),
        isEmpty,
      );
    });
  });

  group('組合與基底', () {
    test('查詢（FTS）＋位置＋低庫存＋標籤的交集', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      await _insertNode(db, id: 's2', name: '書房');
      await _insertTag(db, 't1', '標籤一');

      // 唯一通過全部條件的物品。
      await _insertItem(db, 'i_ok', 's1', '收納箱甲', minQuantity: 5);
      await _insertLot(db, 'l1', 'i_ok', 1, null);
      await _attachTag(db, 'i_ok', 't1');

      // 位置不符（書房）。
      await _insertItem(db, 'i_wrongnode', 's2', '收納箱乙', minQuantity: 5);
      await _insertLot(db, 'l2', 'i_wrongnode', 1, null);
      await _attachTag(db, 'i_wrongnode', 't1');

      // 標籤不符。
      await _insertItem(db, 'i_notag', 's1', '收納箱丙', minQuantity: 5);
      await _insertLot(db, 'l3', 'i_notag', 1, null);

      // 非低庫存（總量 9 > 門檻 1）。
      await _insertItem(db, 'i_notlow', 's1', '收納箱丁', minQuantity: 1);
      await _insertLot(db, 'l4', 'i_notlow', 9, null);
      await _attachTag(db, 'i_notlow', 't1');

      // 查詢不符。
      await _insertItem(db, 'i_unrelated', 's1', '相簿', minQuantity: 5);
      await _insertLot(db, 'l5', 'i_unrelated', 1, null);
      await _attachTag(db, 'i_unrelated', 't1');

      await rebuildItemsFts(db);

      final hits = await search.searchWithFilter(
        '收納箱',
        const ItemFilter(
          lowStockOnly: true,
          tagIds: <String>{'t1'},
          locationNodeId: 's1',
        ),
        now: _now,
      );
      expect(_ids(hits), <String>{'i_ok'});
    });

    test('空查詢無篩選 → 回全部作用中物品，以上限 100 截斷（105 筆種子）', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      for (var index = 1; index <= 105; index++) {
        await _insertItem(
          db,
          'bulk-$index',
          's1',
          '批次${index.toString().padLeft(3, '0')}',
        );
      }
      // 軟刪除物品不在基底（其 FTS 列亦不留）。
      await _insertItem(db, 'i_dead', 's1', '批次999');
      await rebuildItemsFts(db);
      await _softDeleteItem(db, 'i_dead');

      final hits = await search.searchWithFilter(
        '',
        const ItemFilter(),
        now: _now,
      );
      expect(hits, hasLength(100));
      expect(_ids(hits).contains('i_dead'), isFalse);
      // ORDER BY name, id：前 100 筆為名稱最小的 100 個（001–100）。
      expect(hits.first.name, '批次001');
      expect(hits.last.name, '批次100');
    });

    test('軟刪除物品（FTS 列殘留）與軟刪除節點下的物品不出現', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      await _insertNode(db, id: 'c1', name: '冰箱', parentId: 's1');
      await _insertItem(db, 'i1', 's1', '保溫瓶');
      await _insertItem(db, 'i_dead', 's1', '壞掉的收納箱');
      await _insertItem(db, 'i_orphan', 'c1', '孤兒收納箱');
      await rebuildItemsFts(db);

      // 軟刪除 i_dead，並手動補回其 FTS 列（模擬索引未同步的殘留）——
      // 正式路徑由 trigger 刪除；外層 JOIN items 仍須過濾。
      await _softDeleteItem(db, 'i_dead');
      await db.customStatement(
        'INSERT INTO items_fts (item_id, name, notes, tag_names, location_path) '
        "VALUES ('i_dead', '壞掉的收納箱', '', '', '客廳')",
      );

      // FTS 路由：殘留列命中基底，但外層過濾使其不出現。
      final ftsHits = await search.searchWithFilter(
        '收納箱',
        const ItemFilter(),
        now: _now,
      );
      expect(_ids(ftsHits), <String>{'i_orphan'});

      // 無查詢基底同樣排除軟刪除物品。
      final all = await search.searchWithFilter(
        '',
        const ItemFilter(),
        now: _now,
      );
      expect(_ids(all), <String>{'i1', 'i_orphan'});

      // 軟刪除節點下的物品（item 仍作用中）不可見。
      await _softDeleteNode(db, 'c1');
      final afterNodeDelete = await search.searchWithFilter(
        '',
        const ItemFilter(),
        now: _now,
      );
      expect(_ids(afterNodeDelete), <String>{'i1'});

      // FTS 路由同樣排除軟刪除節點下的物品（i_orphan 的 FTS 列仍存在，
      // 由外層 JOIN nodes 過濾；i_dead 的殘留列同樣不命中）。
      final ftsAfterNodeDelete = await search.searchWithFilter(
        '收納箱',
        const ItemFilter(),
        now: _now,
      );
      expect(_ids(ftsAfterNodeDelete), isEmpty);
    });

    test('totalQuantity 與 earliestExpiry 聚合正確（0 庫存批次不參與最早到期）', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');

      // 三批次：2（2026-01-14）＋ 3.5（2026-12-31）＋ 0（2026-06-01）
      // → 總量 5.5、最早到期 2026-01-14（0 庫存批次排除）。
      await _insertItem(db, 'i_multi', 's1', '多批次物品');
      await _insertLot(db, 'lm1', 'i_multi', 2, '2026-01-14');
      await _insertLot(db, 'lm2', 'i_multi', 3.5, '2026-12-31');
      await _insertLot(db, 'lm3', 'i_multi', 0, '2026-06-01');

      // 無批次物品：總量 0、無最早到期。
      await _insertItem(db, 'i_none', 's1', '無批次聚合物品');

      await rebuildItemsFts(db);

      final hits = await search.searchWithFilter(
        '',
        const ItemFilter(),
        now: _now,
      );
      final Map<String, SearchHit> byId = <String, SearchHit>{
        for (final SearchHit hit in hits) hit.itemId: hit,
      };
      expect(byId['i_multi']!.totalQuantity, 5.5);
      expect(byId['i_multi']!.earliestExpiry, DateTime.utc(2026, 1, 14));
      expect(byId['i_none']!.totalQuantity, 0);
      expect(byId['i_none']!.earliestExpiry, isNull);
      // location_path 來自 items_fts（LEFT JOIN）。
      expect(byId['i_multi']!.locationPath, '客廳');
    });

    test('LIKE 路由與無查詢基底皆依 name, id 排序（插入順序無關）', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      await _insertItem(db, 'i_b', 's1', '乙貨物');
      await _insertItem(db, 'i_a', 's1', '甲貨物');
      await rebuildItemsFts(db);

      // SQLite BINARY collation：以 UTF-8 位元組序比較（'乙' = E4…早於
      // '甲' = E7…），與既有 LIKE 路由的 `ORDER BY i.name` 一致。
      final likeHits = await search.searchWithFilter(
        '貨物',
        const ItemFilter(),
        now: _now,
      );
      expect(likeHits.map((SearchHit hit) => hit.name).toList(), <String>[
        '乙貨物',
        '甲貨物',
      ]);

      final allHits = await search.searchWithFilter(
        '',
        const ItemFilter(),
        now: _now,
      );
      expect(allHits.map((SearchHit hit) => hit.name).toList(), <String>[
        '乙貨物',
        '甲貨物',
      ]);
    });

    test('查詢與到期篩選組合（FTS 路由）：只回命中且已過期的物品', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      await _insertItem(db, 'i_hit_exp', 's1', '過期的露營燈');
      await _insertLot(db, 'l1', 'i_hit_exp', 1, '2026-01-10');
      await _insertItem(db, 'i_hit_fresh', 's1', '全新的露營燈');
      await _insertLot(db, 'l2', 'i_hit_fresh', 1, '2026-06-01');
      await _insertItem(db, 'i_other_exp', 's1', '無關的舊電池');
      await _insertLot(db, 'l3', 'i_other_exp', 1, '2026-01-10');
      await rebuildItemsFts(db);

      final hits = await search.searchWithFilter(
        '露營燈',
        const ItemFilter(expiry: ExpiryFilter.expired),
        now: _now,
      );
      expect(_ids(hits), <String>{'i_hit_exp'});
    });

    test('items_fts 殘留重複列不造成結果重複（FTS 基底取每個 item 的最佳 bm25 去重）', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      await _insertItem(db, 'i1', 's1', '保溫瓶');
      await rebuildItemsFts(db);

      // 模擬索引異常：同一 item_id 手動補一列重複的 FTS 列（名稱較長、
      // 排名較差）。
      await db.customStatement(
        'INSERT INTO items_fts (item_id, name, notes, tag_names, location_path) '
        "VALUES ('i1', '保溫瓶備用列', '', '', '客廳')",
      );

      // 兩列皆 MATCH「保溫瓶」：只在命中列中以 GROUP BY item_id 取
      // MIN(bm25)，候選唯一。
      final hits = await search.searchWithFilter(
        '保溫瓶',
        const ItemFilter(),
        now: _now,
      );
      expect(hits, hasLength(1));
      expect(hits.single.itemId, 'i1');
    });

    test('重複列去重後 rank 取最佳命中、location_path 取自最佳排名列（bare column）', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      await _insertItem(db, 'i1', 's1', '保溫瓶');
      await rebuildItemsFts(db);
      // 殘留列：名稱較長（bm25 較差）且 location_path 為舊值。
      await db.customStatement(
        'INSERT INTO items_fts (item_id, name, notes, tag_names, location_path) '
        "VALUES ('i1', '保溫瓶備用列', '', '', '舊位置')",
      );
      // 對照：另一件物品，名稱較長 → 排名較差，應排在 i1 之後。
      await _insertItem(db, 'i2', 's1', '保溫瓶備用列');
      await rebuildItemsFts(db);

      final rows = await db
          .customSelect(
            'SELECT item_id, bm25(items_fts) AS rank FROM items_fts '
            'WHERE items_fts MATCH ?',
            variables: <Variable<Object>>[const Variable<String>('"保溫瓶"')],
          )
          .get();
      // 前置：較短名稱的列 bm25 較小（排名較前）。
      final Map<String, double> ranks = <String, double>{
        for (final QueryRow row in rows)
          row.read<String>('item_id'): row.read<double>('rank'),
      };
      final double best = ranks['i1']!;
      final double stale = rows
          .where((QueryRow row) => row.read<double>('rank') != best)
          .map((QueryRow row) => row.read<double>('rank'))
          .first;
      expect(best, lessThan(stale));

      final hits = await search.searchWithFilter(
        '保溫瓶',
        const ItemFilter(),
        now: _now,
      );

      expect(hits.map((SearchHit hit) => hit.itemId).toList(), ['i1', 'i2']);
      // 位置麵包屑來自 i1 的最佳排名列（非殘留列的「舊位置」）。
      expect(hits.first.locationPath, '客廳');
    });

    test('最小 rowid 的殘留列不匹配查詢時，物品仍可被搜尋（去重只看命中列）', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      await _insertItem(db, 'i1', 's1', '保溫瓶');
      await rebuildItemsFts(db);

      // 物品改名後索引未同步：rowid 較小的舊列仍是舊名稱，另補一列新名稱。
      await db.customStatement(
        "UPDATE items SET name = '保溫瓶大' WHERE id = 'i1'",
      );
      await db.customStatement(
        'INSERT INTO items_fts (item_id, name, notes, tag_names, location_path) '
        "VALUES ('i1', '保溫瓶大', '', '', '客廳')",
      );

      // 查詢新名稱：只有 rowid 較大的新列匹配；去重不看未命中的舊列，
      // 物品不會被隱藏。
      final hits = await search.searchWithFilter(
        '保溫瓶大',
        const ItemFilter(),
        now: _now,
      );
      expect(_ids(hits), <String>{'i1'});
      expect(hits.single.name, '保溫瓶大');

      // 查詢舊名稱：舊列仍匹配，同樣找得到（且不重複）。
      final staleHits = await search.searchWithFilter(
        '保溫瓶',
        const ItemFilter(),
        now: _now,
      );
      expect(_ids(staleHits), <String>{'i1'});
    });

    test('自訂提醒天數 30：今天 +10 天列入快到期，hit 帶出 remindDaysBefore', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      // 提醒天數 30：今天（2026-01-15）+10 天 = 2026-01-25，在門檻內。
      await _insertItem(db, 'i_c30', 's1', '長效藥品', remindDaysBefore: 30);
      await _insertLot(db, 'l1', 'i_c30', 1, '2026-01-25');
      // 對照組：無自訂門檻（預設 3 天）的同日期 → 不列入快到期。
      await _insertItem(db, 'i_default', 's1', '同日期物品');
      await _insertLot(db, 'l2', 'i_default', 1, '2026-01-25');
      await rebuildItemsFts(db);

      final hits = await search.searchWithFilter(
        '',
        const ItemFilter(expiry: ExpiryFilter.expiringSoon),
        now: _now,
      );
      expect(_ids(hits), <String>{'i_c30'});
      expect(hits.single.remindDaysBefore, 30);

      // 任何路由下 hit 皆帶出物品自訂門檻（供徽章顯示「N 天後到期」）。
      final all = await search.searchWithFilter(
        '',
        const ItemFilter(),
        now: _now,
      );
      final Map<String, SearchHit> byId = <String, SearchHit>{
        for (final SearchHit hit in all) hit.itemId: hit,
      };
      expect(byId['i_c30']!.remindDaysBefore, 30);
      expect(byId['i_default']!.remindDaysBefore, isNull);
    });
  });

  group('watchWithFilter 即時串流（審查 C）', () {
    test('資料變動（改名、批次異動、軟刪除）後發出新結果', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      final FixedClock clock = FixedClock(_now);
      final DriftNodeRepository nodes = DriftNodeRepository(db, clock: clock);
      final DriftItemRepository items = DriftItemRepository(db, clock: clock);
      final Node space = await nodes.createSpace('客廳', TemplateType.custom);
      final Item item = await items.createItem(nodeId: space.id, name: '保溫瓶');
      final ItemLot lot1 = await items.addLot(
        item.id,
        quantity: 2,
        expiryDate: DateTime.utc(2026, 1, 10),
      );

      final StreamWatcher<List<SearchHit>> watcher =
          StreamWatcher<List<SearchHit>>(
            search.watchWithFilter(
              '保溫瓶',
              const ItemFilter(expiry: ExpiryFilter.expired),
              now: _now,
            ),
          );
      addTearDown(watcher.dispose);

      // 第一筆：初始查詢結果。
      final List<SearchHit> initial = await watcher.next();
      expect(_ids(initial), <String>{item.id});
      expect(initial.single.totalQuantity, 2);
      expect(initial.single.remindDaysBefore, isNull);

      // 改名（typed update：同交易刷新 FTS 並發出更新通知）→ 品名更新。
      final Future<List<SearchHit>> renameEvent = watcher.next();
      await items.updateItem(item.id, name: '保溫瓶大');
      expect((await renameEvent).single.name, '保溫瓶大');

      // 新增批次 → 總量 6。
      final ItemLot lot2 = await items.addLot(
        item.id,
        quantity: 4,
        expiryDate: DateTime.utc(2026, 6, 1),
      );
      final Future<List<SearchHit>> addLotEvent = watcher.next();
      expect((await addLotEvent).single.totalQuantity, 6);

      // 扣減批次數量 → 總量 3。
      final Future<List<SearchHit>> deductEvent = watcher.next();
      await items.adjustLotQuantity(lot2.id, 1);
      expect((await deductEvent).single.totalQuantity, 3);

      // 排除 lot1 的 0 庫存影響確認：lot1 仍是 2、lot2 為 1 → 3。

      // 軟刪除物品（updates 明確指定 items 通知；trigger 同步刪 FTS 列）
      // → 結果清空。
      final Future<List<SearchHit>> deleteEvent = watcher.next();
      await db.customUpdate(
        'UPDATE items SET deleted_at = 2000 WHERE id = ?',
        variables: <Variable<Object>>[Variable<Object>(item.id)],
        updates: <ResultSetImplementation<Object, Object>>{db.items},
      );
      expect(await deleteEvent, isEmpty);
      // 讓 lot1 標記避免未使用警告（後續無斷言需求）。
      expect(lot1.quantity, 2);
    });

    test('標籤附加後，標籤篩選的 stream 發出新結果', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      final FixedClock clock = FixedClock(_now);
      final DriftNodeRepository nodes = DriftNodeRepository(db, clock: clock);
      final DriftItemRepository items = DriftItemRepository(db, clock: clock);
      final DriftTagRepository tags = DriftTagRepository(db, clock: clock);
      final Node space = await nodes.createSpace('客廳', TemplateType.custom);
      final Item item = await items.createItem(nodeId: space.id, name: '保溫瓶');
      final Tag campTag = await tags.findOrCreateTag('露營');

      final StreamWatcher<List<SearchHit>> watcher =
          StreamWatcher<List<SearchHit>>(
            search.watchWithFilter(
              '',
              ItemFilter(tagIds: <String>{campTag.id}),
              now: _now,
            ),
          );
      addTearDown(watcher.dispose);

      // 初始：無標籤 → 空清單。
      expect(await watcher.next(), isEmpty);

      // 附加標籤（typed：發出更新通知）→ 命中。
      final Future<List<SearchHit>> attachEvent = watcher.next();
      await tags.attachTag(item.id, campTag.id);
      final List<SearchHit> attached = await attachEvent;
      expect(_ids(attached), <String>{item.id});

      // 移除標籤 → 移出結果。
      final Future<List<SearchHit>> detachEvent = watcher.next();
      await tags.detachTag(item.id, campTag.id);
      expect(await detachEvent, isEmpty);
    });

    test('searchWithFilter 為獨立一次性查詢，結果與 watchWithFilter 首筆一致', () async {
      final db = createTestDatabase();
      final search = DriftSearchRepository(db);
      await _insertNode(db, id: 's1', name: '客廳');
      await _insertItem(db, 'i1', 's1', '保溫瓶');
      await rebuildItemsFts(db);

      // 一次性查詢：回傳 Future，不訂閱 stream。
      final List<SearchHit> hits = await search.searchWithFilter(
        '保溫瓶',
        const ItemFilter(),
        now: _now,
      );
      expect(_ids(hits), <String>{'i1'});

      // 與即時串流的首筆結果一致。
      final List<SearchHit> firstEvent = await search
          .watchWithFilter('保溫瓶', const ItemFilter(), now: _now)
          .first;
      expect(_ids(firstEvent), _ids(hits));
      expect(firstEvent.single.name, hits.single.name);
      expect(firstEvent.single.locationPath, hits.single.locationPath);
    });
  });
}

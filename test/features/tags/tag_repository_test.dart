import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/search/data/drift_search_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/tags/data/drift_tag_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/stream_watcher.dart';
import '../../helpers/test_database.dart';

/// TagRepository 資料層測試：findOrCreate 不重複建立、attach／detach／
/// rename／delete 後 FTS `tag_names` 立即變化（可被 SearchRepository 以
/// 標籤名搜尋到／搜尋不到）、item_tags 軟刪除列保留與例外分流。
void main() {
  late AppDatabase db;
  late DriftNodeRepository nodes;
  late DriftItemRepository items;
  late DriftTagRepository tags;
  late DriftSearchRepository search;
  late String spaceId;

  setUp(() async {
    db = createTestDatabase();
    nodes = DriftNodeRepository(db, clock: FixedClock(_t0));
    items = DriftItemRepository(db, clock: FixedClock(_t0));
    tags = DriftTagRepository(db, clock: FixedClock(_t0));
    search = DriftSearchRepository(db);
    spaceId = (await nodes.createSpace('書房', TemplateType.bookshelf)).id;
  });

  /// 直接讀取 items_fts 的 tag_names（驗證索引內容本身）。
  Future<String?> ftsTagNames(String itemId) async {
    final rows = await db
        .customSelect(
          'SELECT tag_names FROM items_fts WHERE item_id = ?',
          variables: [Variable.withString(itemId)],
          readsFrom: {db.itemsFts},
        )
        .get();
    return rows.isEmpty ? null : rows.single.readNullable<String>('tag_names');
  }

  /// 直接讀取 item_tags 列（含軟刪除者）。
  Future<List<(String, int?)>> itemTagRows(String itemId) async {
    final rows = await db
        .customSelect(
          'SELECT tag_id, deleted_at FROM item_tags WHERE item_id = ?',
          variables: [Variable.withString(itemId)],
        )
        .get();
    return [
      for (final QueryRow row in rows)
        (row.read<String>('tag_id'), row.readNullable<int>('deleted_at')),
    ];
  }

  test('findOrCreateTag：同名作用中標籤直接回傳、不重複建立；名稱 trim', () async {
    final Tag first = await tags.findOrCreateTag('露營用品');
    final Tag duplicate = await tags.findOrCreateTag('露營用品');
    expect(duplicate.id, first.id);

    final Tag trimmed = await tags.findOrCreateTag('  露營用品  ');
    expect(trimmed.id, first.id);

    final rows = await db.select(db.tags).get();
    expect(rows, hasLength(1));
    expect(rows.single.name, '露營用品');
    expect(rows.single.deletedAt, isNull);

    // 名稱空白 → ArgumentError。
    await expectLater(tags.findOrCreateTag('   '), throwsArgumentError);
    await expectLater(tags.findOrCreateTag(''), throwsArgumentError);
  });

  test('attach 後 FTS tag_names 立即更新且可被搜尋；detach 後搜尋不到', () async {
    final Item item = await items.createItem(nodeId: spaceId, name: '頭燈');
    final Tag tag = await tags.findOrCreateTag('露營用品');

    await tags.attachTag(item.id, tag.id);

    expect(await ftsTagNames(item.id), '露營用品');
    final List<(String, int?)> rows = await itemTagRows(item.id);
    expect(rows, hasLength(1));
    expect(rows.single.$1, tag.id);
    expect(rows.single.$2, isNull);
    // 3 字以上走 FTS route，以標籤名搜尋命中。
    final hits = await search.search('露營用品');
    expect(hits, hasLength(1));
    expect(hits.single.itemId, item.id);

    // 重複 attach → no-op（不重複列、FTS 不變）。
    await tags.attachTag(item.id, tag.id);
    expect(await itemTagRows(item.id), hasLength(1));
    expect(await ftsTagNames(item.id), '露營用品');

    await tags.detachTag(item.id, tag.id);

    expect(await ftsTagNames(item.id), '');
    expect(await search.search('露營用品'), isEmpty);
    // item_tags 列保留（軟刪除）。
    final List<(String, int?)> afterDetach = await itemTagRows(item.id);
    expect(afterDetach, hasLength(1));
    expect(afterDetach.single.$2, isNotNull);
  });

  test('detach 後重新 attach 復活同一列；detach 兩次拋 EntityNotFoundException', () async {
    final Item item = await items.createItem(nodeId: spaceId, name: '頭燈');
    final Tag tag = await tags.findOrCreateTag('露營用品');
    await tags.attachTag(item.id, tag.id);
    await tags.detachTag(item.id, tag.id);
    final List<(String, int?)> detached = await itemTagRows(item.id);

    await tags.attachTag(item.id, tag.id);
    final List<(String, int?)> revived = await itemTagRows(item.id);
    // 復活同一列（tag_id 相同、deleted_at 清回 null）。
    expect(revived.single.$1, detached.single.$1);
    expect(revived.single.$2, isNull);
    expect(await itemTagRows(item.id), hasLength(1));

    // 再 detach 成功；第三次 detach → EntityNotFoundException。
    await tags.detachTag(item.id, tag.id);
    await expectLater(
      tags.detachTag(item.id, tag.id),
      throwsA(isA<EntityNotFoundException>()),
    );
  });

  test('對不存在／已刪除的物品或標籤 attach/detach → EntityNotFoundException', () async {
    final Item item = await items.createItem(nodeId: spaceId, name: '頭燈');
    final Tag tag = await tags.findOrCreateTag('露營用品');

    await expectLater(
      tags.attachTag('ghost', tag.id),
      throwsA(isA<EntityNotFoundException>()),
    );
    await expectLater(
      tags.attachTag(item.id, 'ghost-tag'),
      throwsA(isA<EntityNotFoundException>()),
    );
    await expectLater(
      tags.detachTag(item.id, 'ghost-tag'),
      throwsA(isA<EntityNotFoundException>()),
    );

    await tags.deleteTag(tag.id);
    await expectLater(
      tags.attachTag(item.id, tag.id),
      throwsA(isA<EntityNotFoundException>()),
    );
  });

  test('renameTag：舊名搜不到、新名搜得到；同名標籤與空白名稱被拒', () async {
    final Item item = await items.createItem(nodeId: spaceId, name: '頭燈');
    final Tag tag = await tags.findOrCreateTag('露營用品');
    await tags.attachTag(item.id, tag.id);
    expect(await search.search('露營用品'), hasLength(1));

    await tags.renameTag(tag.id, '戶外裝備');

    expect(await search.search('露營用品'), isEmpty);
    expect(await search.search('戶外裝備'), hasLength(1));
    expect((await search.search('戶外裝備')).single.itemId, item.id);

    // 改成已存在的另一個作用中標籤名 → ArgumentError，名稱不變。
    final Tag other = await tags.findOrCreateTag('廚房用品');
    await expectLater(tags.renameTag(other.id, '戶外裝備'), throwsArgumentError);
    final Tag? reloaded = await (db.select(
      db.tags,
    )..where((tbl) => tbl.id.equals(other.id))).getSingleOrNull();
    expect(reloaded!.name, '廚房用品');

    // 空白名稱 → ArgumentError。
    await expectLater(tags.renameTag(tag.id, '   '), throwsArgumentError);
    // 不存在的標籤 → EntityNotFoundException。
    await expectLater(
      tags.renameTag('ghost', '任何名稱'),
      throwsA(isA<EntityNotFoundException>()),
    );
  });

  test('deleteTag：軟刪除後搜尋不到、item_tags 列仍在，FTS tag_names 立即排除', () async {
    final Item item = await items.createItem(nodeId: spaceId, name: '頭燈');
    final Tag kept = await tags.findOrCreateTag('廚房用品');
    final Tag removed = await tags.findOrCreateTag('露營用品');
    await tags.attachTag(item.id, kept.id);
    await tags.attachTag(item.id, removed.id);
    expect(await ftsTagNames(item.id), contains('露營用品'));

    await tags.deleteTag(removed.id);

    // FTS 立即只剩保留的標籤。
    expect(await ftsTagNames(item.id), '廚房用品');
    expect(await search.search('露營用品'), isEmpty);
    expect(await search.search('廚房用品'), hasLength(1));

    // tags 列軟刪除（deleted_at 已設）；item_tags 兩列皆保留且未刪。
    final List<Tag> tagRows = await db.select(db.tags).get();
    expect(tagRows, hasLength(2));
    final Map<String, Tag> byId = <String, Tag>{
      for (final Tag tag in tagRows) tag.id: tag,
    };
    expect(byId[removed.id]!.deletedAt, isNotNull);
    expect(byId[kept.id]!.deletedAt, isNull);
    final List<(String, int?)> links = await itemTagRows(item.id);
    expect(links, hasLength(2));
    for (final (String, int?) link in links) {
      expect(link.$2, isNull);
    }

    // 重複刪除 → EntityNotFoundException。
    await expectLater(
      tags.deleteTag(removed.id),
      throwsA(isA<EntityNotFoundException>()),
    );
  });

  test('deleteTag 後 findOrCreateTag 同名 → 建立新列（新 id），舊列維持軟刪除', () async {
    final Tag first = await tags.findOrCreateTag('露營用品');
    await tags.deleteTag(first.id);

    final Tag recreated = await tags.findOrCreateTag('露營用品');

    // 新列（新 id、作用中），不是復活舊列。
    expect(recreated.id, isNot(first.id));
    expect(recreated.deletedAt, isNull);
    expect(recreated.name, '露營用品');
    final List<Tag> rows = await db.select(db.tags).get();
    expect(rows, hasLength(2));
    final Map<String, Tag> byId = <String, Tag>{
      for (final Tag tag in rows) tag.id: tag,
    };
    expect(byId[first.id]!.deletedAt, isNotNull);
    expect(byId[recreated.id]!.deletedAt, isNull);
  });

  test('watchActiveTags／watchTagsOfItem：排序穩定且隨資料變動發出新值', () async {
    final Item item = await items.createItem(nodeId: spaceId, name: '頭燈');
    final Tag b = await tags.findOrCreateTag('戶外裝備');
    final Tag a = await tags.findOrCreateTag('露營用品');

    // watchTagsOfItem：附加後發出（依名稱排序：戶外裝備 → 露營用品）。
    final itemWatcher = StreamWatcher<List<Tag>>(tags.watchTagsOfItem(item.id));
    addTearDown(itemWatcher.dispose);
    expect(await itemWatcher.next(), isEmpty);
    final Future<List<Tag>> afterAttach = itemWatcher.next();
    await tags.attachTag(item.id, a.id);
    final List<Tag> attached = await afterAttach;
    expect(attached.map((Tag tag) => tag.id), <String>[a.id]);

    final Future<List<Tag>> afterSecondAttach = itemWatcher.next();
    await tags.attachTag(item.id, b.id);
    final List<Tag> both = await afterSecondAttach;
    expect(
      both.map((Tag tag) => tag.name),
      orderedEquals(<String>['戶外裝備', '露營用品']),
    );

    // watchActiveTags：全庫標籤清單（依名稱排序）；軟刪除後移除。
    final allWatcher = StreamWatcher<List<Tag>>(tags.watchActiveTags());
    addTearDown(allWatcher.dispose);
    final List<Tag> allInitial = await allWatcher.next();
    expect(allInitial, hasLength(2));

    final Future<List<Tag>> afterDelete = allWatcher.next();
    await tags.deleteTag(b.id);
    final List<Tag> allAfter = await afterDelete;
    expect(allAfter.map((Tag tag) => tag.id), <String>[a.id]);
  });
}

final DateTime _t0 = DateTime.utc(2026, 1, 1, 12, 0);

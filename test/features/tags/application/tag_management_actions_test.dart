import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/search/data/drift_search_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/tags/application/tag_management_error_messages.dart';
import 'package:my_home_inventory/features/tags/application/tag_providers.dart';
import 'package:my_home_inventory/features/tags/data/drift_tag_repository.dart';

import '../../../helpers/fixed_clock.dart';
import '../../../helpers/test_database.dart';

/// TagManagementActions（rename／delete）與 activeTagsProvider 的成功與
/// 失敗路徑（沿用 tag_actions 測試模式）。
final DateTime _t0 = DateTime.utc(2026, 1, 1, 12, 0);

typedef _Seeded = ({Item headlamp, Item passport, Tag camping, Tag documents});

/// 種子：書房 → 頭燈（帶標籤「露營用品」）、護照（帶標籤「證件」）。
Future<_Seeded> _seed(AppDatabase db) async {
  final FixedClock clock = FixedClock(_t0);
  final DriftNodeRepository nodes = DriftNodeRepository(db, clock: clock);
  final DriftItemRepository items = DriftItemRepository(db, clock: clock);
  final DriftTagRepository tags = DriftTagRepository(db, clock: clock);
  final String spaceId = (await nodes.createSpace(
    '書房',
    TemplateType.custom,
  )).id;
  final Item headlamp = await items.createItem(nodeId: spaceId, name: '頭燈');
  final Item passport = await items.createItem(nodeId: spaceId, name: '護照');
  final Tag camping = await tags.findOrCreateTag('露營用品');
  final Tag documents = await tags.findOrCreateTag('證件');
  await tags.attachTag(headlamp.id, camping.id);
  await tags.attachTag(passport.id, documents.id);
  return (
    headlamp: headlamp,
    passport: passport,
    camping: camping,
    documents: documents,
  );
}

List<FlutterErrorDetails> _installErrorCollector() {
  final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
  final FlutterExceptionHandler? original = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    reported.add(details);
  };
  addTearDown(() => FlutterError.onError = original);
  return reported;
}

Future<Tag?> _tagById(AppDatabase db, String id) {
  return (db.select(
    db.tags,
  )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
}

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late TagManagementActions actions;
  late DriftSearchRepository search;

  setUp(() async {
    db = createTestDatabase();
    container = ProviderContainer(
      overrides: <Override>[
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(FixedClock(_t0)),
      ],
    );
    addTearDown(container.dispose);
    actions = container.read(tagManagementActionsProvider.notifier);
    search = DriftSearchRepository(db);
  });

  test('activeTagsProvider：依名稱（BINARY collation）排序列出作用中標籤，刪除標籤後即時移除', () async {
    final _Seeded seeded = await _seed(db);
    // autoDispose provider：保持監聽以維持訂閱。
    final Completer<List<Tag>> changed = Completer<List<Tag>>();
    container.listen(activeTagsProvider, (
      AsyncValue<List<Tag>>? previous,
      AsyncValue<List<Tag>> next,
    ) {
      final List<Tag>? tags = next.value;
      if (!changed.isCompleted && tags != null && tags.length == 1) {
        changed.complete(tags);
      }
    });
    final List<Tag> initial = await container.read(activeTagsProvider.future);
    // SQLite BINARY collation：'證'(U+8B49) 早於 '露'(U+9732)。
    expect(initial.map((Tag tag) => tag.name), ['證件', '露營用品']);

    // 以 repository 直接軟刪除 → live query 發出新值。
    await DriftTagRepository(
      db,
      clock: FixedClock(_t0),
    ).deleteTag(seeded.camping.id);

    final List<Tag> after = await changed.future;
    expect(after.map((Tag tag) => tag.name), ['證件']);
  });

  test('rename 成功：名稱更新、state 為 AsyncData，FTS 同步（新名稱搜得到、舊名稱搜不到）', () async {
    final _Seeded seeded = await _seed(db);
    expect((await search.search('露營用品')).single.itemId, seeded.headlamp.id);

    final bool renamed = await actions.rename(seeded.camping.id, '戶外裝備');

    expect(renamed, isTrue);
    expect(
      container.read(tagManagementActionsProvider),
      isA<AsyncData<void>>(),
    );
    final Tag? reloaded = await _tagById(db, seeded.camping.id);
    expect(reloaded!.name, '戶外裝備');
    // FTS 的 tag_names 已同步：新名稱搜得到、舊名稱搜不到。
    expect((await search.search('戶外裝備')).single.itemId, seeded.headlamp.id);
    expect(await search.search('露營用品'), isEmpty);
    // 物品本身的品名仍可搜尋。
    expect((await search.search('頭燈')).single.itemId, seeded.headlamp.id);
  });

  test('rename 失敗（同名標籤已存在）→ false + AsyncError(ArgumentError)、上報 tag_management、名稱不變', () async {
    final _Seeded seeded = await _seed(db);
    final List<FlutterErrorDetails> reported = _installErrorCollector();

    final bool renamed = await actions.rename(seeded.camping.id, '證件');

    expect(renamed, isFalse);
    final AsyncValue<void> state = container.read(tagManagementActionsProvider);
    expect(state, isA<AsyncError<void>>());
    expect(state.error, isA<ArgumentError>());
    expect(reported, hasLength(1));
    expect(reported.single.library, 'tag_management');
    final Tag? reloaded = await _tagById(db, seeded.camping.id);
    expect(reloaded!.name, '露營用品');
    expect(tagManagementErrorMessage(state.error!), '同名標籤已存在');
    // FTS 未被改動。
    expect((await search.search('露營用品')).single.itemId, seeded.headlamp.id);
  });

  test('delete 成功：標籤軟刪除、FTS 排除、item_tags 列保留、物品仍在', () async {
    final _Seeded seeded = await _seed(db);
    expect((await search.search('露營用品')).single.itemId, seeded.headlamp.id);

    final bool deleted = await actions.delete(seeded.camping.id);

    expect(deleted, isTrue);
    expect(
      container.read(tagManagementActionsProvider),
      isA<AsyncData<void>>(),
    );
    final Tag? tag = await _tagById(db, seeded.camping.id);
    expect(tag!.deletedAt, _t0.millisecondsSinceEpoch);
    // FTS：以標籤名稱搜不到（tag_names 已排除）。
    expect(await search.search('露營用品'), isEmpty);
    // item_tags 列保留（軟刪除標籤不刪除連結列）。
    final List<ItemTag> links = await (db.select(
      db.itemTags,
    )..where((tbl) => tbl.itemId.equals(seeded.headlamp.id))).get();
    expect(links, hasLength(1));
    expect(links.single.tagId, seeded.camping.id);
    expect(links.single.deletedAt, isNull);
    // 物品仍在，且仍以品名搜得到。
    final Item? item = await (db.select(
      db.items,
    )..where((tbl) => tbl.id.equals(seeded.headlamp.id))).getSingleOrNull();
    expect(item, isNotNull);
    expect(item!.deletedAt, isNull);
    expect((await search.search('頭燈')).single.itemId, seeded.headlamp.id);
    // 另一個標籤與其物品不受影響。
    expect((await search.search('證件')).single.itemId, seeded.passport.id);
  });

  test(
    'delete 失敗（標籤不存在）→ false + AsyncError(EntityNotFoundException)、上報',
    () async {
      final List<FlutterErrorDetails> reported = _installErrorCollector();

      final bool deleted = await actions.delete('ghost');

      expect(deleted, isFalse);
      final AsyncValue<void> state = container.read(
        tagManagementActionsProvider,
      );
      expect(
        state,
        isA<AsyncError<void>>().having(
          (AsyncError<void> error) => error.error,
          'error',
          isA<EntityNotFoundException>().having(
            (EntityNotFoundException e) => e.entityType,
            'entityType',
            'Tag',
          ),
        ),
      );
      expect(reported, hasLength(1));
      expect(reported.single.library, 'tag_management');
      expect(tagManagementErrorMessage(state.error!), '標籤已不存在，可能已被刪除');
      expect(tagManagementErrorMessage(Exception('x')), '操作失敗，請再試一次');
    },
  );
}

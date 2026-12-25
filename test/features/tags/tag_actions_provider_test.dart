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
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/tags/application/tag_actions_provider.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/test_database.dart';

/// TagActionsNotifier（findOrCreate／attach／detach／rename／delete）的
/// 成功與失敗路徑（沿用 node_actions 測試模式）。
final DateTime _t0 = DateTime.utc(2026, 1, 1, 12, 0);

ProviderContainer _createContainer(AppDatabase db) {
  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[databaseProvider.overrideWithValue(db)],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('findOrCreate 成功：回傳標籤、state 為 AsyncData；同名回用既有標籤', () async {
    final db = createTestDatabase();
    final ProviderContainer container = _createContainer(db);
    final TagActionsNotifier notifier = container.read(
      tagActionsProvider.notifier,
    );

    final Tag first = await notifier
        .findOrCreate('露營用品')
        .then((Tag? tag) => tag!);
    final Tag second = (await notifier.findOrCreate('露營用品'))!;

    expect(second.id, first.id);
    expect(container.read(tagActionsProvider), isA<AsyncData<void>>());
    final List<Tag> rows = await db.select(db.tags).get();
    expect(rows, hasLength(1));
  });

  test(
    'findOrCreate 失敗（空白名稱）→ null、AsyncError（ArgumentError）、上報 tag_actions',
    () async {
      final db = createTestDatabase();
      final ProviderContainer container = _createContainer(db);
      final TagActionsNotifier notifier = container.read(
        tagActionsProvider.notifier,
      );

      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);

      final Tag? tag = await notifier.findOrCreate('   ');

      expect(tag, isNull);
      final AsyncValue<void> state = container.read(tagActionsProvider);
      expect(state, isA<AsyncError<void>>());
      expect(state.error, isA<ArgumentError>());
      expect(reported, hasLength(1));
      expect(reported.single.library, 'tag_actions');
      // 未建立任何列。
      expect(await db.select(db.tags).get(), isEmpty);
    },
  );

  test(
    'attach／detach 成功：item_tags 變動；重複 detach → false + AsyncError',
    () async {
      final db = createTestDatabase();
      final DriftNodeRepository nodes = DriftNodeRepository(
        db,
        clock: FixedClock(_t0),
      );
      final String spaceId = (await nodes.createSpace(
        '書房',
        TemplateType.custom,
      )).id;
      final ProviderContainer container = _createContainer(db);
      final TagActionsNotifier notifier = container.read(
        tagActionsProvider.notifier,
      );
      final Item item = await DriftItemRepository(
        db,
        clock: FixedClock(_t0),
      ).createItem(nodeId: spaceId, name: '頭燈');
      final Tag tag = (await notifier.findOrCreate('露營用品'))!;

      final bool attached = await notifier.attach(item.id, tag.id);
      expect(attached, isTrue);
      final List<ItemTag> links = await (db.select(
        db.itemTags,
      )..where((tbl) => tbl.itemId.equals(item.id))).get();
      expect(links, hasLength(1));
      expect(links.single.tagId, tag.id);
      expect(links.single.deletedAt, isNull);

      final bool detached = await notifier.detach(item.id, tag.id);
      expect(detached, isTrue);

      // 重複 detach：EntityNotFoundException 經 reportError 上報（測試環境
      // 視未預期錯誤為失敗，先安裝收集器）。
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);

      final bool again = await notifier.detach(item.id, tag.id);
      expect(again, isFalse);
      final AsyncValue<void> state = container.read(tagActionsProvider);
      expect(state, isA<AsyncError<void>>());
      expect(state.error, isA<EntityNotFoundException>());
      expect(reported, hasLength(1));
      expect(reported.single.library, 'tag_actions');
    },
  );

  test('rename 成功改標籤名稱；delete 成功軟刪除；重複 delete → false', () async {
    final db = createTestDatabase();
    final DriftNodeRepository nodes = DriftNodeRepository(
      db,
      clock: FixedClock(_t0),
    );
    final String spaceId = (await nodes.createSpace(
      '書房',
      TemplateType.custom,
    )).id;
    final ProviderContainer container = _createContainer(db);
    final TagActionsNotifier notifier = container.read(
      tagActionsProvider.notifier,
    );
    final Item item = await DriftItemRepository(
      db,
      clock: FixedClock(_t0),
    ).createItem(nodeId: spaceId, name: '頭燈');
    final Tag tag = (await notifier.findOrCreate('露營用品'))!;
    await notifier.attach(item.id, tag.id);

    final bool renamed = await notifier.rename(tag.id, '戶外裝備');
    expect(renamed, isTrue);
    final Tag? reloaded = await (db.select(
      db.tags,
    )..where((tbl) => tbl.id.equals(tag.id))).getSingleOrNull();
    expect(reloaded!.name, '戶外裝備');

    final bool deleted = await notifier.delete(tag.id);
    expect(deleted, isTrue);
    final Tag? afterDelete = await (db.select(
      db.tags,
    )..where((tbl) => tbl.id.equals(tag.id))).getSingleOrNull();
    expect(afterDelete!.deletedAt, isNotNull);
    // item_tags 列保留。
    final List<ItemTag> links = await (db.select(
      db.itemTags,
    )..where((tbl) => tbl.itemId.equals(item.id))).get();
    expect(links, hasLength(1));

    // 重複刪除：例外經 reportError 上報（先安裝收集器）。
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    final bool again = await notifier.delete(tag.id);
    expect(again, isFalse);
    expect(container.read(tagActionsProvider), isA<AsyncError<void>>());
    expect(reported, hasLength(1));
  });
}

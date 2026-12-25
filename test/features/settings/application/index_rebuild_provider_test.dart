import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/search/data/search_repository_providers.dart';
import 'package:my_home_inventory/features/search/domain/item_filter.dart';
import 'package:my_home_inventory/features/search/domain/search_hit.dart';
import 'package:my_home_inventory/features/search/domain/search_repository.dart';
import 'package:my_home_inventory/features/settings/application/index_rebuild_provider.dart';

import '../../../helpers/test_database.dart';

/// 記錄 `rebuildItemsFts` 呼叫次數的假 repository（其餘能力不查 DB）。
final class _RecordingSearchRepository implements SearchRepository {
  int rebuildCalls = 0;
  Object? rebuildError;

  @override
  Future<void> rebuildItemsFts() async {
    rebuildCalls++;
    final Object? error = rebuildError;
    if (error != null) {
      throw error;
    }
  }

  @override
  Future<List<SearchHit>> search(String rawQuery) async => const <SearchHit>[];

  @override
  Future<List<SearchHit>> searchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  }) async {
    return const <SearchHit>[];
  }

  @override
  Stream<List<SearchHit>> watchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  }) {
    return Stream<List<SearchHit>>.value(const <SearchHit>[]);
  }
}

void main() {
  ProviderContainer createContainer(_RecordingSearchRepository repo) {
    final container = ProviderContainer(
      overrides: <Override>[searchRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('rebuild 成功：呼叫 rebuildItemsFts 一次、state 為 AsyncData、回傳 true', () async {
    final repo = _RecordingSearchRepository();
    final container = createContainer(repo);
    final IndexRebuildNotifier notifier = container.read(
      indexRebuildProvider.notifier,
    );
    expect(container.read(indexRebuildProvider), isA<AsyncData<void>>());

    final bool rebuilt = await notifier.rebuild();

    expect(rebuilt, isTrue);
    expect(repo.rebuildCalls, 1);
    expect(container.read(indexRebuildProvider), isA<AsyncData<void>>());
  });

  test('rebuild 失敗：回傳 false、state 為 AsyncError、上報 index_rebuild', () async {
    final repo = _RecordingSearchRepository()
      ..rebuildError = StateError('測試用：索引重建失敗');
    final container = createContainer(repo);
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    final bool rebuilt = await container
        .read(indexRebuildProvider.notifier)
        .rebuild();

    expect(rebuilt, isFalse);
    final AsyncValue<void> state = container.read(indexRebuildProvider);
    expect(state, isA<AsyncError<void>>());
    expect(state.error, isA<StateError>());
    expect(reported, hasLength(1));
    expect(reported.single.library, 'index_rebuild');
  });

  test('以真實 DB 驗證：索引被清空後 rebuild 還原為可搜尋', () async {
    final db = createTestDatabase();
    final container = ProviderContainer(
      overrides: <Override>[databaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    await db.customStatement(
      "INSERT INTO nodes (id, parent_id, name, node_type, template_type, material_path, updated_at) VALUES ('s1', NULL, '客廳', 'SPACE', 'CUSTOM', '/s1/', 1)",
    );
    await db.customStatement(
      "INSERT INTO items (id, node_id, name, updated_at) VALUES ('i1', 's1', '保溫瓶', 1)",
    );
    final search = container.read(searchRepositoryProvider);
    await search.rebuildItemsFts();
    expect(await search.search('保溫瓶'), hasLength(1));

    // 模擬索引損毀。
    await db.customStatement('DELETE FROM items_fts');
    expect(await search.search('保溫瓶'), isEmpty);

    final bool rebuilt = await container
        .read(indexRebuildProvider.notifier)
        .rebuild();

    expect(rebuilt, isTrue);
    expect(await search.search('保溫瓶'), hasLength(1));
  });
}

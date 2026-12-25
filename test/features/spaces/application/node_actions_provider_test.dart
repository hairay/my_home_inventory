import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/spaces/application/node_actions_provider.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';

import '../../../helpers/fixed_clock.dart';
import '../../../helpers/test_database.dart';

/// 與 repository 測試一致的固定時間。
final DateTime _t1 = DateTime.utc(2026, 1, 15, 8, 30);

ProviderContainer _createContainer(AppDatabase db) {
  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[databaseProvider.overrideWithValue(db)],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('createSpace 成功 → 回傳 true、state 為 AsyncData', () async {
    final db = createTestDatabase();
    final ProviderContainer container = _createContainer(db);
    final NodeActionsNotifier notifier = container.read(
      nodeActionsProvider.notifier,
    );

    final bool ok = await notifier.createSpace('冰箱', TemplateType.fridge);

    expect(ok, isTrue);
    expect(container.read(nodeActionsProvider), isA<AsyncData<void>>());
  });

  test('renameNode 失敗（空名稱）→ 回傳 false、state 為 AsyncError', () async {
    final db = createTestDatabase();
    final DriftNodeRepository repo = DriftNodeRepository(
      db,
      clock: FixedClock(_t1),
    );
    final Node space = await repo.createSpace('客廳', TemplateType.custom);
    final ProviderContainer container = _createContainer(db);
    final NodeActionsNotifier notifier = container.read(
      nodeActionsProvider.notifier,
    );

    final bool ok = await notifier.renameNode(space.id, '   ');

    expect(ok, isFalse);
    final AsyncValue<void> state = container.read(nodeActionsProvider);
    expect(state, isA<AsyncError<void>>());
    expect(state.error, isA<ArgumentError>());
    // 節點名稱未被改動。
    expect((await repo.getNode(space.id))!.name, '客廳');
  });

  test('動作失敗時例外經 FlutterError.reportError 上報（library: node_actions）', () async {
    final db = createTestDatabase();
    final ProviderContainer container = _createContainer(db);
    final NodeActionsNotifier notifier = container.read(
      nodeActionsProvider.notifier,
    );

    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    final bool ok = await notifier.deleteSubtree('ghost');

    // 沒有監聽者的情況下（本測試未 listen provider state），錯誤仍上報。
    expect(ok, isFalse);
    expect(container.read(nodeActionsProvider), isA<AsyncError<void>>());
    expect(reported, hasLength(1));
    expect(reported.single.library, 'node_actions');
    expect(reported.single.exception, isA<EntityNotFoundException>());
  });
}

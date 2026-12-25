import 'package:drift/drift.dart' hide isNull, isNotNull;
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
import 'package:my_home_inventory/features/trash/application/trash_providers.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';
import 'package:my_home_inventory/features/trash/domain/trash_repository.dart';

import '../../../helpers/fixed_clock.dart';
import '../../../helpers/test_database.dart';

/// TrashActionsNotifier（整批還原）的成功與失敗路徑。
final DateTime _t0 = DateTime.utc(2026, 1, 1, 12, 0);

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late TrashActionsNotifier notifier;

  setUp(() {
    db = createTestDatabase();
    container = ProviderContainer(
      overrides: <Override>[
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(FixedClock(_t0)),
      ],
    );
    addTearDown(container.dispose);
    notifier = container.read(trashActionsProvider.notifier);
  });

  /// 書房 → 置物櫃 → 相簿、遙控器；軟刪除置物櫃子樹（1 節點、2 物品；
  /// 所屬空間不在批次內）。
  Future<SoftDeleteResult> seedDeletedBatch() async {
    final FixedClock clock = FixedClock(_t0);
    final DriftNodeRepository nodes = DriftNodeRepository(db, clock: clock);
    final DriftItemRepository items = DriftItemRepository(db, clock: clock);
    final String spaceId = (await nodes.createSpace(
      '書房',
      TemplateType.custom,
    )).id;
    final Node box = await nodes.createContainer(
      spaceId,
      '置物櫃',
      TemplateType.custom,
    );
    await items.createItem(nodeId: box.id, name: '相簿');
    await items.createItem(nodeId: box.id, name: '遙控器');
    return DriftTrashRepository(db, clock: clock).softDeleteSubtree(box.id);
  }

  test('restoreBatch 成功：回還原結果、state 為 AsyncData、節點與物品已還原', () async {
    final SoftDeleteResult deleted = await seedDeletedBatch();
    expect(container.read(trashActionsProvider), isA<AsyncData<void>>());

    final RestoreResult? result = await notifier.restoreBatch(deleted.batchId);

    expect(result, isNotNull);
    expect(result!.nodeCount, 1);
    expect(result.itemCount, 2);
    expect(container.read(trashActionsProvider), isA<AsyncData<void>>());
    final List<QueryRow> nodes = await db
        .customSelect('SELECT deleted_at, delete_batch_id FROM nodes')
        .get();
    for (final QueryRow row in nodes) {
      expect(row.readNullable<int>('deleted_at'), isNull);
      expect(row.readNullable<String>('delete_batch_id'), isNull);
    }
    final List<QueryRow> items = await db
        .customSelect('SELECT deleted_at, delete_batch_id FROM items')
        .get();
    expect(items, hasLength(2));
    for (final QueryRow row in items) {
      expect(row.readNullable<int>('deleted_at'), isNull);
      expect(row.readNullable<String>('delete_batch_id'), isNull);
    }
  });

  test('restoreBatch 失敗（批次不存在）→ null + AsyncError(EntityNotFoundException)、上報 trash_actions', () async {
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    final RestoreResult? result = await notifier.restoreBatch('no-such-batch');

    expect(result, isNull);
    final AsyncValue<void> state = container.read(trashActionsProvider);
    expect(state, isA<AsyncError<void>>());
    expect(
      state.error,
      isA<EntityNotFoundException>().having(
        (EntityNotFoundException e) => e.entityType,
        'entityType',
        'DeleteBatch',
      ),
    );
    expect(reported, hasLength(1));
    expect(reported.single.library, 'trash_actions');
  });

  test('trashActionErrorMessage：EntityNotFoundException → 批次已不存在；其餘 → 通用', () {
    expect(
      trashActionErrorMessage(
        const EntityNotFoundException('DeleteBatch', 'x'),
      ),
      '此批次已不存在，可能已被還原或清除',
    );
    expect(trashActionErrorMessage(StateError('x')), '還原失敗，請再試一次');
  });
}

import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/settings/application/maintenance_provider.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';
import 'package:my_home_inventory/features/trash/data/trash_repository_providers.dart';

import '../../../helpers/fake_trash_repository.dart';
import '../../../helpers/fixed_clock.dart';
import '../../../helpers/test_database.dart';

final DateTime _t31 = DateTime.utc(2026, 2, 12, 8, 0);
final DateTime _purgeTime = DateTime.utc(2026, 3, 15, 8, 0);
const int _seedTime = 1000;

/// 收集 `FlutterError.reportError` 上報的例外（測試環境會把未預期錯誤
/// 記為失敗）。
List<FlutterErrorDetails> installErrorCollector() {
  final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
  final FlutterExceptionHandler? original = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    reported.add(details);
  };
  addTearDown(() => FlutterError.onError = original);
  return reported;
}

/// 種子：空間 A（作用中）下
/// * I1（於 T−31 軟刪除）：media `photos/i1.jpg`（thumb `thumbs/i1_s.jpg`）、
///   `photos/shared.jpg`、`photos/missing.jpg`、`../escape.jpg`；
/// * I_live（作用中）：media `photos/shared.jpg`（與 I1 共用同一路徑）。
Future<void> _seedForFileCleanup(AppDatabase db) async {
  await db.customStatement(
    'INSERT INTO nodes (id, parent_id, name, node_type, template_type, '
    "material_path, updated_at) VALUES ('A', NULL, '空間A', 'SPACE', 'CUSTOM', "
    "'/A/', ?)",
    [_seedTime],
  );
  for (final (String id, String name) in [('I1', '鮮奶'), ('I_live', '雨傘')]) {
    await db.customStatement(
      'INSERT INTO items (id, node_id, name, updated_at) '
      "VALUES (?, 'A', ?, ?)",
      [id, name, _seedTime],
    );
  }
  Future<void> media(String id, String itemId, String path, String? thumb) {
    return db.customStatement(
      'INSERT INTO media (id, item_id, file_path, thumb_path, media_type, '
      'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [id, itemId, path, thumb, 'IMAGE', _seedTime, _seedTime],
    );
  }

  await media('m-i1', 'I1', 'photos/i1.jpg', 'thumbs/i1_s.jpg');
  await media('m-shared-i1', 'I1', 'photos/shared.jpg', null);
  await media('m-missing', 'I1', 'photos/missing.jpg', null);
  await media('m-escape', 'I1', '../escape.jpg', null);
  await media('m-live-shared', 'I_live', 'photos/shared.jpg', null);
  await DriftTrashRepository(db, clock: FixedClock(_t31)).softDeleteItem('I1');
}

Future<File> _createFile(Directory baseDir, String relativePath) async {
  final File file = File(
    '${baseDir.path}${Platform.pathSeparator}$relativePath',
  );
  await file.parent.create(recursive: true);
  await file.writeAsBytes(<int>[1, 2, 3]);
  return file;
}

void main() {
  late Directory baseDir;
  setUp(() async {
    baseDir = await Directory.systemTemp.createTemp('maintenance_test_base');
  });
  tearDown(() async {
    await deleteTempDirectory(baseDir);
  });

  group('MaintenanceService.purgeAndClean', () {
    test(
      '以真實檔案驗證：purge 計數、deletedFiles、keptReferenced、missing、failed 與摘要欄位',
      () async {
        final db = createTestDatabase();
        await _seedForFileCleanup(db);
        final File i1File = await _createFile(baseDir, 'photos/i1.jpg');
        final File thumbFile = await _createFile(baseDir, 'thumbs/i1_s.jpg');
        final File sharedFile = await _createFile(baseDir, 'photos/shared.jpg');
        final File escapeFile = await _createFile(baseDir, 'escape.jpg');

        final MaintenanceService service = MaintenanceService(
          database: db,
          trashRepository: DriftTrashRepository(
            db,
            clock: FixedClock(_purgeTime),
          ),
          clock: FixedClock(_purgeTime),
        );

        final MaintenanceSummary summary = await service.purgeAndClean(
          baseDir,
          trigger: MaintenanceTrigger.manual,
        );

        // 摘要來源與時間取自注入時鐘。
        expect(summary.trigger, MaintenanceTrigger.manual);
        expect(summary.ranAt, _purgeTime);

        // purge：I1 與其 4 筆 media 硬刪；路徑去重排序。
        expect(summary.purge.purgedItems, 1);
        expect(summary.purge.purgedNodes, 0);
        expect(summary.purge.purgedMedia, 4);
        expect(summary.purge.relativePaths, [
          '../escape.jpg',
          'photos/i1.jpg',
          'photos/missing.jpg',
          'photos/shared.jpg',
          'thumbs/i1_s.jpg',
        ]);

        // 檔案：刪除無引用者、保留仍被 I_live 參照的共用檔、不存在者記為
        // missing、逃逸路徑記為 failed（不靜默）。
        expect(summary.deletedFiles, ['photos/i1.jpg', 'thumbs/i1_s.jpg']);
        expect(summary.keptReferenced, ['photos/shared.jpg']);
        expect(summary.missingFiles, ['photos/missing.jpg']);
        expect(summary.failed.keys, ['../escape.jpg']);
        expect(
          summary.failed['../escape.jpg'],
          'rejected: escapes base directory',
        );

        expect(i1File.existsSync(), isFalse);
        expect(thumbFile.existsSync(), isFalse);
        expect(sharedFile.existsSync(), isTrue);
        expect(escapeFile.existsSync(), isTrue);

        // DB：I1 已清除，I_live 與其 media 仍在。
        final List<QueryRow> items = await db
            .customSelect('SELECT id FROM items ORDER BY id')
            .get();
        expect(items.map((QueryRow row) => row.read<String>('id')), ['I_live']);
        final List<QueryRow> mediaIds = await db
            .customSelect('SELECT id FROM media ORDER BY id')
            .get();
        expect(mediaIds.map((QueryRow row) => row.read<String>('id')), [
          'm-live-shared',
        ]);
      },
    );

    test('purgeExpired 拋 StateError（保留政策）→ 原樣向上傳播，且不刪任何檔案、DB 不變', () async {
      final db = createTestDatabase();
      // 不一致資料：B 於 T−31 軟刪除，但子節點 D 仍作用中；B 下的 i1
      // （含 media photos/i1.jpg）亦於 T−31 軟刪除。
      await db.customStatement(
        'INSERT INTO nodes (id, parent_id, name, node_type, template_type, '
        "material_path, updated_at) VALUES ('A', NULL, '空間A', 'SPACE', "
        "'CUSTOM', '/A/', ?)",
        [_seedTime],
      );
      await db.customStatement(
        'INSERT INTO nodes (id, parent_id, name, node_type, template_type, '
        "material_path, updated_at, deleted_at) VALUES ('B', 'A', '箱子B', "
        "'CONTAINER', 'CUSTOM', '/A/B/', ?, ?)",
        [_seedTime, _t31.millisecondsSinceEpoch],
      );
      await db.customStatement(
        'INSERT INTO nodes (id, parent_id, name, node_type, template_type, '
        "material_path, updated_at) VALUES ('D', 'B', '內盒D', 'CONTAINER', "
        "'CUSTOM', '/A/B/D/', ?)",
        [_seedTime],
      );
      await db.customStatement(
        'INSERT INTO items (id, node_id, name, updated_at, deleted_at) '
        "VALUES ('i1', 'B', '相簿', ?, ?)",
        [_seedTime, _t31.millisecondsSinceEpoch],
      );
      await db.customStatement(
        'INSERT INTO media (id, item_id, file_path, media_type, created_at, '
        "updated_at, deleted_at) VALUES ('m1', 'i1', 'photos/i1.jpg', "
        "'IMAGE', ?, ?, ?)",
        [_seedTime, _seedTime, _t31.millisecondsSinceEpoch],
      );
      final File i1File = await _createFile(baseDir, 'photos/i1.jpg');
      final QueryRow before = await db
          .customSelect('SELECT COUNT(*) AS n FROM media')
          .getSingle();

      final MaintenanceService service = MaintenanceService(
        database: db,
        trashRepository: DriftTrashRepository(
          db,
          clock: FixedClock(_purgeTime),
        ),
        clock: FixedClock(_purgeTime),
      );

      await expectLater(
        service.purgeAndClean(baseDir, trigger: MaintenanceTrigger.manual),
        throwsA(isA<StateError>()),
      );

      // 交易回滾、未 commit → 不刪任何檔案。
      expect(i1File.existsSync(), isTrue);
      final QueryRow after = await db
          .customSelect('SELECT COUNT(*) AS n FROM media')
          .getSingle();
      expect(after.read<int>('n'), before.read<int>('n'));
    });

    test('無過期資料：回傳全零摘要，不觸碰檔案系統', () async {
      final db = createTestDatabase();
      final File untouched = await _createFile(baseDir, 'photos/untouched.jpg');
      final MaintenanceService service = MaintenanceService(
        database: db,
        trashRepository: DriftTrashRepository(
          db,
          clock: FixedClock(_purgeTime),
        ),
        clock: FixedClock(_purgeTime),
      );

      final MaintenanceSummary summary = await service.purgeAndClean(
        baseDir,
        trigger: MaintenanceTrigger.startup,
      );

      expect(summary.trigger, MaintenanceTrigger.startup);
      expect(summary.purge.purgedItems, 0);
      expect(summary.deletedFiles, isEmpty);
      expect(summary.keptReferenced, isEmpty);
      expect(summary.missingFiles, isEmpty);
      expect(summary.failed, isEmpty);
      expect(untouched.existsSync(), isTrue);
      expect(summary.toString(), startsWith('MaintenanceSummary(startup, '));
      expect(
        summary.toString(),
        endsWith(
          'items: 0, nodes: 0, files: 0, kept: 0, missing: 0, failed: 0)',
        ),
      );
    });
  });

  group('MaintenanceNotifier（lastMaintenanceProvider）', () {
    ProviderContainer createContainer(CountingTrashRepository repo) {
      final container = ProviderContainer(
        overrides: <Override>[
          databaseProvider.overrideWithValue(createTestDatabase()),
          clockProvider.overrideWithValue(FixedClock(_purgeTime)),
          mediaBaseDirectoryProvider.overrideWith((Ref ref) async => baseDir),
          trashRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('啟動清理於初始化時執行一次（重複觸發為 no-op），結果以 startup 來源記錄', () async {
      final repo = CountingTrashRepository();
      final container = createContainer(repo);
      final MaintenanceNotifier notifier = container.read(
        lastMaintenanceProvider.notifier,
      );
      expect(container.read(lastMaintenanceProvider).value, isNull);

      await notifier.runAtStartup();
      await notifier.runAtStartup();
      await notifier.runAtStartup();

      expect(repo.purgeCalls, 1);
      final AsyncValue<MaintenanceSummary?> state = container.read(
        lastMaintenanceProvider,
      );
      expect(state, isA<AsyncData<MaintenanceSummary?>>());
      expect(state.value?.trigger, MaintenanceTrigger.startup);
      expect(state.value?.ranAt, _purgeTime);
    });

    test('啟動清理失敗：state 轉為 AsyncError（設定頁副標題可見）、上報 maintenance、不拋出', () async {
      final repo = CountingTrashRepository()
        ..purgeError = StateError('測試用：啟動清理失敗');
      final container = createContainer(repo);
      final List<FlutterErrorDetails> reported = installErrorCollector();

      await container.read(lastMaintenanceProvider.notifier).runAtStartup();

      expect(repo.purgeCalls, 1);
      expect(reported, hasLength(1));
      expect(reported.single.library, 'maintenance');
      expect(reported.single.exception, isA<StateError>());
      // 與手動清理失敗同一呈現：state 為 AsyncError（「上次清理未完成」
      // 副標題覆蓋自動與手動兩種來源）；`.value` 為 null（無摘要可顯示）。
      expect(
        container.read(lastMaintenanceProvider),
        isA<AsyncError<MaintenanceSummary?>>(),
      );
      expect(container.read(lastMaintenanceProvider).value, isNull);
    });

    test('手動清理成功：回傳摘要、state 為 AsyncData 且來源為 manual', () async {
      final repo = CountingTrashRepository();
      final container = createContainer(repo);

      final MaintenanceSummary? summary = await container
          .read(lastMaintenanceProvider.notifier)
          .runManually();

      expect(summary, isNotNull);
      expect(summary!.trigger, MaintenanceTrigger.manual);
      expect(summary.ranAt, _purgeTime);
      expect(repo.purgeCalls, 1);
      expect(container.read(lastMaintenanceProvider).value, equals(summary));
    });

    test('手動清理失敗：回傳 null、state 為 AsyncError、上報 maintenance', () async {
      final repo = CountingTrashRepository()
        ..purgeError = StateError('測試用：手動清理失敗');
      final container = createContainer(repo);
      final List<FlutterErrorDetails> reported = installErrorCollector();

      final MaintenanceSummary? summary = await container
          .read(lastMaintenanceProvider.notifier)
          .runManually();

      expect(summary, isNull);
      final AsyncValue<MaintenanceSummary?> state = container.read(
        lastMaintenanceProvider,
      );
      expect(state, isA<AsyncError<MaintenanceSummary?>>());
      expect(state.error, isA<StateError>());
      expect(reported, hasLength(1));
      expect(reported.single.library, 'maintenance');
    });
  });

  group('maintenanceErrorMessage', () {
    test('StateError → 保留政策訊息；其餘 → 通用訊息', () {
      expect(
        maintenanceErrorMessage(StateError('purgeExpired: ...')),
        contains('資料狀態與保留政策不一致'),
      );
      expect(maintenanceErrorMessage(Exception('other')), '清理失敗，請再試一次');
    });
  });
}

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/camera_capture/data/drift_barcode_cache_repository.dart';
import 'package:my_home_inventory/features/camera_capture/domain/barcode_lookup_coordinator.dart';
import 'package:my_home_inventory/features/camera_capture/domain/barcode_lookup_service.dart';
import 'package:my_home_inventory/features/camera_capture/domain/barcode_lookup_state.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/test_database.dart';

final DateTime _t0 = DateTime.utc(2026, 12, 26, 8, 0);

final class _FakeLookupService implements BarcodeLookupService {
  _FakeLookupService({this.response, this.error});

  BarcodeLookupResult? response;
  Object? error;
  int callCount = 0;

  @override
  Future<BarcodeLookupResult?> lookup(String barcode) async {
    callCount++;
    if (error != null) {
      throw error!;
    }
    return response;
  }
}

void main() {
  late AppDatabase db;
  late DriftBarcodeCacheRepository cacheRepo;

  setUp(() {
    db = createTestDatabase();
    cacheRepo = DriftBarcodeCacheRepository(db, clock: FixedClock(_t0));
  });

  tearDown(() async {
    await db.close();
  });

  group(
    'TC-BAR-01: barcode_cache offline-first & USER override precedence',
    () {
      test(
        'cached USER entry returns offline hit without calling network',
        () async {
          await cacheRepo.saveUserOverride(
            barcode: '4710088412345',
            productName: '義美全脂鮮乳',
            brand: '義美',
          );
          final remote = _FakeLookupService(
            response: const BarcodeLookupResult(
              barcode: '4710088412345',
              productName: 'External Name Should Not Be Used',
              source: BarcodeSource.openFoodFacts,
              fromCache: false,
            ),
          );
          final coordinator = BarcodeLookupCoordinator(
            cacheRepository: cacheRepo,
            lookupService: remote,
          );

          final state = await coordinator.lookup('  4710088412345  ');

          expect(remote.callCount, 0);
          expect(state, isA<BarcodeLookupCacheHit>());
          final hit = (state as BarcodeLookupCacheHit).result;
          expect(hit.productName, '義美全脂鮮乳');
          expect(hit.source, BarcodeSource.user);
          expect(hit.fromCache, isTrue);
        },
      );

      test('saveExternal never overwrites an active USER override', () async {
        await cacheRepo.saveUserOverride(
          barcode: '4710088412345',
          productName: '使用者自訂品名',
        );

        final saved = await cacheRepo.saveExternal(
          barcode: '4710088412345',
          productName: '外部資料庫品名',
          source: BarcodeSource.openFoodFacts,
        );

        expect(saved, isFalse);
        final row = await cacheRepo.getByBarcode('4710088412345');
        expect(row, isNotNull);
        expect(row!.productName, '使用者自訂品名');
        expect(row.source, 'USER');
      });

      test('USER override replaces existing external cache entry', () async {
        await cacheRepo.saveExternal(
          barcode: '4710088412345',
          productName: '舊外部名稱',
          source: BarcodeSource.openFoodFacts,
        );

        await cacheRepo.saveUserOverride(
          barcode: '4710088412345',
          productName: '新使用者名稱',
        );

        final row = await cacheRepo.getByBarcode('4710088412345');
        expect(row!.productName, '新使用者名稱');
        expect(row.source, 'USER');
      });
    },
  );

  group('BarcodeLookupCoordinator state machine', () {
    test(
      'empty barcode yields idle without hitting cache or network',
      () async {
        final remote = _FakeLookupService();
        final coordinator = BarcodeLookupCoordinator(
          cacheRepository: cacheRepo,
          lookupService: remote,
        );

        final state = await coordinator.lookup('   ');
        expect(state, isA<BarcodeLookupIdle>());
        expect(remote.callCount, 0);
      },
    );

    test('cache miss fetches external, saves cache, then hits cache', () async {
      final remote = _FakeLookupService(
        response: const BarcodeLookupResult(
          barcode: '9789573317241',
          productName: '測試書籍',
          source: BarcodeSource.openLibrary,
          fromCache: false,
        ),
      );
      final coordinator = BarcodeLookupCoordinator(
        cacheRepository: cacheRepo,
        lookupService: remote,
      );

      final first = await coordinator.lookup('9789573317241');
      expect(first, isA<BarcodeLookupExternalHit>());
      expect(remote.callCount, 1);

      final second = await coordinator.lookup('9789573317241');
      expect(second, isA<BarcodeLookupCacheHit>());
      expect(remote.callCount, 1);
      expect(
        (second as BarcodeLookupCacheHit).result.source,
        BarcodeSource.openLibrary,
      );
    });

    test('external returning null yields BarcodeLookupMiss', () async {
      final remote = _FakeLookupService(response: null);
      final coordinator = BarcodeLookupCoordinator(
        cacheRepository: cacheRepo,
        lookupService: remote,
      );

      final state = await coordinator.lookup('1234567890123');
      expect(state, isA<BarcodeLookupMiss>());
    });

    test(
      'external throwing error reports and yields BarcodeLookupOfflineMiss',
      () async {
        final previousOnError = FlutterError.onError;
        final reported = <FlutterErrorDetails>[];
        FlutterError.onError = reported.add;
        addTearDown(() => FlutterError.onError = previousOnError);

        final remote = _FakeLookupService(error: Exception('no network'));
        final coordinator = BarcodeLookupCoordinator(
          cacheRepository: cacheRepo,
          lookupService: remote,
        );

        final state = await coordinator.lookup('1234567890123');
        expect(state, isA<BarcodeLookupOfflineMiss>());
        expect(reported, hasLength(1));
      },
    );
  });
}

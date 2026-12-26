import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/services/local_barcode_service.dart';
import 'package:my_home_inventory/core/services/local_ocr_service.dart';
import 'package:my_home_inventory/features/camera_capture/data/drift_barcode_cache_repository.dart';
import 'package:my_home_inventory/features/camera_capture/presentation/capture_page.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/test_database.dart';

final DateTime _t0 = DateTime.utc(2026, 12, 26, 8, 0);

GoRouter _captureRouter() => GoRouter(
  initialLocation: '/capture',
  routes: <RouteBase>[
    GoRoute(
      path: '/capture',
      builder: (BuildContext context, GoRouterState state) =>
          const CapturePage(),
    ),
    GoRoute(
      path: '/items/:itemId',
      builder: (BuildContext context, GoRouterState state) =>
          Scaffold(body: Text('item:${state.pathParameters['itemId']}')),
    ),
  ],
);

void main() {
  late AppDatabase db;
  late DriftNodeRepository nodes;
  late DriftItemRepository items;
  late DriftBarcodeCacheRepository barcodeCache;

  setUp(() async {
    db = createTestDatabase();
    nodes = DriftNodeRepository(db, clock: FixedClock(_t0));
    items = DriftItemRepository(db, clock: FixedClock(_t0));
    barcodeCache = DriftBarcodeCacheRepository(db, clock: FixedClock(_t0));
    await nodes.createSpace('冰箱', TemplateType.fridge);
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets(
    'OCR parse shows confidence badge and unconfirmed save keeps needs_confirm=1',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      addTearDown(() => disposeTreeBeforeClose(tester));
      await pumpApp(
        tester,
        db: db,
        clock: FixedClock(_t0),
        router: _captureRouter(),
      );

      await tester.enterText(
        find.byKey(const Key('capture_ocr_text_field')),
        '有效日期 115.12.01',
      );
      await tester.tap(find.byKey(const Key('capture_parse_ocr_button')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('capture_ocr_confidence_badge')),
        findsOneWidget,
      );
      expect(find.textContaining('高信心'), findsOneWidget);
      expect(find.textContaining('建議到期日：2026-12-01'), findsOneWidget);
      expect(
        find.byKey(const Key('capture_needs_confirm_banner')),
        findsOneWidget,
      );

      await tester.enterText(find.byKey(const Key('capture_name_field')), '鮮乳');
      await tester.enterText(
        find.byKey(const Key('capture_barcode_field')),
        '4710088412345',
      );
      await tester.tap(find.byKey(const Key('capture_save_button')));
      await tester.pumpAndSettle();

      final createdItems = await items.findByBarcode('4710088412345');
      expect(createdItems, hasLength(1));
      expect(createdItems.single.name, '鮮乳');

      final lots = await items.activeLots(createdItems.single.id);
      expect(lots, hasLength(1));
      expect(lots.single.expiryDate, '2026-12-01');
      expect(lots.single.expiryNeedsConfirm, isTrue);
      expect(lots.single.ocrConfidence, 'HIGH');

      final cached = await barcodeCache.getByBarcode('4710088412345');
      expect(cached, isNotNull);
      expect(cached!.productName, '鮮乳');
      expect(cached.source, 'USER');
    },
  );

  testWidgets(
    'analyzeImage uses injected OcrService/BarcodeService and hits USER cache',
    (WidgetTester tester) async {
      addTearDown(() => disposeTreeBeforeClose(tester));
      await barcodeCache.saveUserOverride(
        barcode: '4710088412345',
        productName: '豆漿',
      );

      await pumpApp(
        tester,
        db: db,
        clock: FixedClock(_t0),
        router: _captureRouter(),
        overrides: [
          ocrServiceProvider.overrideWithValue(
            LocalOcrService(textExtractor: (_) async => 'EXP 2569/05/20'),
          ),
          barcodeServiceProvider.overrideWithValue(
            LocalBarcodeService(
              scanner: (_) async => <String>['4710088412345'],
            ),
          ),
        ],
      );

      await tester.enterText(
        find.byKey(const Key('capture_image_path_field')),
        '/tmp/soy_milk.jpg',
      );
      await tester.tap(find.byKey(const Key('capture_analyze_button')));
      await tester.pumpAndSettle();

      expect(find.textContaining('命中個人條碼記憶'), findsOneWidget);
      expect(find.textContaining('建議到期日：2026-05-20'), findsOneWidget);
      final listFinder = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('capture_name_field')),
        200,
        scrollable: listFinder,
      );
      final nameField = tester.widget<TextField>(
        find.byKey(const Key('capture_name_field')),
      );
      expect(nameField.controller?.text, '豆漿');
    },
  );

  testWidgets('camera and gallery buttons populate image path field', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    addTearDown(() => disposeTreeBeforeClose(tester));

    await pumpApp(
      tester,
      db: db,
      clock: FixedClock(_t0),
      router: _captureRouter(),
      overrides: [
        imagePickerServiceProvider.overrideWithValue(
          _FakeImagePickerService(
            cameraPath: '/mock/camera_shot.jpg',
            galleryPath: '/mock/gallery_photo.jpg',
          ),
        ),
      ],
    );

    await tester.tap(find.byKey(const Key('capture_pick_camera_button')));
    await tester.pumpAndSettle();
    final pathField = tester.widget<TextField>(
      find.byKey(const Key('capture_image_path_field')),
    );
    expect(pathField.controller?.text, '/mock/camera_shot.jpg');
    expect(find.byKey(const Key('capture_image_preview')), findsOneWidget);

    await tester.tap(find.byKey(const Key('capture_pick_gallery_button')));
    await tester.pumpAndSettle();
    expect(pathField.controller?.text, '/mock/gallery_photo.jpg');
  });
}

final class _FakeImagePickerService implements ImagePickerService {
  const _FakeImagePickerService({this.cameraPath, this.galleryPath});

  final String? cameraPath;
  final String? galleryPath;

  @override
  Future<String?> pickFromCamera() async => cameraPath;

  @override
  Future<String?> pickFromGallery() async => galleryPath;
}

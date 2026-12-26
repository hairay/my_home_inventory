import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/camera_capture/data/http_barcode_lookup_service.dart';

void main() {
  test('Open Food Facts lookup prefers product_name_zh', () async {
    final service = HttpBarcodeLookupService(
      httpGet: (uri) async {
        expect(uri.host, 'world.openfoodfacts.org');
        return <String, Object?>{
          'status': 1,
          'product': <String, Object?>{
            'product_name': 'Milk',
            'product_name_zh': '全脂鮮乳',
            'brands': '義美',
            'categories': '乳製品',
          },
        };
      },
    );

    final result = await service.lookup('4710088412345');
    expect(result, isNotNull);
    expect(result!.productName, '全脂鮮乳');
    expect(result.brand, '義美');
    expect(result.source, BarcodeSource.openFoodFacts);
    expect(result.fromCache, isFalse);
  });

  test('ISBN barcode queries Open Library first', () async {
    final requestedHosts = <String>[];
    final service = HttpBarcodeLookupService(
      httpGet: (uri) async {
        requestedHosts.add(uri.host);
        return <String, Object?>{'title': 'Flutter 實戰'};
      },
    );

    final result = await service.lookup('9789573317241');
    expect(requestedHosts, <String>['openlibrary.org']);
    expect(result, isNotNull);
    expect(result!.productName, 'Flutter 實戰');
    expect(result.source, BarcodeSource.openLibrary);
  });

  test('returns null when product is not found (status != 1)', () async {
    final service = HttpBarcodeLookupService(
      httpGet: (_) async => <String, Object?>{'status': 0},
    );
    expect(await service.lookup('4710088412345'), isNull);
  });
}

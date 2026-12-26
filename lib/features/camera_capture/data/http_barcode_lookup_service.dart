import 'dart:convert';
import 'dart:io';

import 'package:my_home_inventory/core/database/tables/enums.dart';

import '../domain/barcode_lookup_service.dart';
import '../domain/barcode_lookup_state.dart';

/// Injectable GET transport returning decoded JSON body or `null` for 404.
typedef JsonHttpGet = Future<Map<String, Object?>?> Function(Uri uri);

/// Remote barcode metadata lookup client supporting Open Food Facts (default)
/// and Open Library (for ISBN-10 / ISBN-13 barcodes).
///
/// The HTTP getter is injectable so tests never hit the real network.
final class HttpBarcodeLookupService implements BarcodeLookupService {
  HttpBarcodeLookupService({
    this.httpGet,
    this.timeout = const Duration(seconds: 5),
  });

  final JsonHttpGet? httpGet;
  final Duration timeout;

  @override
  Future<BarcodeLookupResult?> lookup(String barcode) async {
    final normalized = barcode.trim();
    if (normalized.isEmpty) {
      return null;
    }

    if (_looksLikeIsbn(normalized)) {
      final book = await _lookupOpenLibrary(normalized);
      if (book != null) {
        return book;
      }
    }
    return _lookupOpenFoodFacts(normalized);
  }

  Future<BarcodeLookupResult?> _lookupOpenFoodFacts(String barcode) async {
    final uri = Uri.https(
      'world.openfoodfacts.org',
      '/api/v2/product/$barcode.json',
      <String, String>{
        'fields': 'product_name,product_name_zh,brands,categories',
      },
    );
    final json = await _getJson(uri);
    if (json == null || json['status'] != 1) {
      return null;
    }
    final product = json['product'];
    if (product is! Map<String, Object?>) {
      return null;
    }
    final nameZh = _nonEmpty(product['product_name_zh']);
    final name = nameZh ?? _nonEmpty(product['product_name']);
    if (name == null) {
      return null;
    }
    return BarcodeLookupResult(
      barcode: barcode,
      productName: name,
      brand: _nonEmpty(product['brands']),
      defaultCategory: _nonEmpty(product['categories']),
      source: BarcodeSource.openFoodFacts,
      fromCache: false,
    );
  }

  Future<BarcodeLookupResult?> _lookupOpenLibrary(String isbn) async {
    final uri = Uri.https('openlibrary.org', '/isbn/$isbn.json');
    final json = await _getJson(uri);
    if (json == null) {
      return null;
    }
    final title = _nonEmpty(json['title']);
    if (title == null) {
      return null;
    }
    return BarcodeLookupResult(
      barcode: isbn,
      productName: title,
      defaultCategory: '書籍',
      source: BarcodeSource.openLibrary,
      fromCache: false,
    );
  }

  Future<Map<String, Object?>?> _getJson(Uri uri) async {
    final injected = httpGet;
    if (injected != null) {
      return injected(uri);
    }
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'my_home_inventory/0.1 (local-first)',
      );
      final response = await request.close().timeout(timeout);
      if (response.statusCode == HttpStatus.notFound) {
        return null;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('條碼查詢 API 回傳錯誤狀態 ${response.statusCode}', uri: uri);
      }
      final body = await utf8.decodeStream(response).timeout(timeout);
      final decoded = jsonDecode(body);
      return decoded is Map<String, Object?> ? decoded : null;
    } finally {
      client.close(force: true);
    }
  }

  bool _looksLikeIsbn(String code) {
    final digits = code.replaceAll('-', '');
    return digits.startsWith('978') ||
        digits.startsWith('979') ||
        digits.length == 10;
  }

  String? _nonEmpty(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

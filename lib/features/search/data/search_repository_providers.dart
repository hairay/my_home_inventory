import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/search/data/drift_search_repository.dart';
import 'package:my_home_inventory/features/search/domain/search_repository.dart';

/// 全文搜尋 repository provider（注入資料庫）。
///
/// Provider 接線與其實作同層放置，`lib/core` 不反向依賴 features。
final searchRepositoryProvider = Provider<SearchRepository>((ref) {
  return DriftSearchRepository(ref.watch(databaseProvider));
});

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/tags/data/drift_tag_repository.dart';
import 'package:my_home_inventory/features/tags/domain/tag_repository.dart';

/// 標籤 repository provider（注入資料庫與時鐘）。
///
/// Provider 接線與其實作同層放置，`lib/core` 不反向依賴 features。
final tagRepositoryProvider = Provider<TagRepository>((ref) {
  return DriftTagRepository(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  );
});

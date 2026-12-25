import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';
import 'package:my_home_inventory/features/trash/domain/trash_repository.dart';

/// 最近刪除（資源回收桶）repository provider（注入資料庫與時鐘）。
///
/// Provider 接線與其實作同層放置，`lib/core` 不反向依賴 features。
final trashRepositoryProvider = Provider<TrashRepository>((ref) {
  return DriftTrashRepository(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  );
});

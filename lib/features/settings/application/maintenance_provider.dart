import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/services/media_file_cleanup_service.dart';
import 'package:my_home_inventory/core/utils/clock.dart';
import 'package:my_home_inventory/features/trash/data/trash_repository_providers.dart';
import 'package:my_home_inventory/features/trash/domain/trash_repository.dart';

/// 清理的觸發來源：App 啟動時自動執行，或使用者在設定頁手動執行。
enum MaintenanceTrigger { startup, manual }

/// 一次資料清理（purge + 檔案清理）的結果摘要，供設定頁顯示
/// 「上一次執行的時間與數量」。
class MaintenanceSummary {
  const MaintenanceSummary({
    required this.trigger,
    required this.ranAt,
    required this.purge,
    required this.deletedFiles,
    required this.keptReferenced,
    required this.missingFiles,
    required this.failed,
  });

  /// 本次清理的觸發來源。
  final MaintenanceTrigger trigger;

  /// 執行時間（取自注入時鐘；UTC instant）。
  final DateTime ranAt;

  /// 資料庫硬刪除的統計（`purgeExpired` 的結果）。
  final PurgeResult purge;

  /// 已刪除的實體檔案（相對路徑）。
  final List<String> deletedFiles;

  /// 仍被 `media`／`nodes.background_image_path` 參照而保留的檔案。
  final List<String> keptReferenced;

  /// 資料庫已清除但磁碟上本來就不存在的檔案。
  final List<String> missingFiles;

  /// 刪除失敗或被拒絕的檔案（相對路徑 → 原因）；不靜默吞錯。
  final Map<String, String> failed;

  @override
  String toString() =>
      'MaintenanceSummary(${trigger.name}, ${ranAt.toIso8601String()}, '
      'items: ${purge.purgedItems}, nodes: ${purge.purgedNodes}, '
      'files: ${deletedFiles.length}, kept: ${keptReferenced.length}, '
      'missing: ${missingFiles.length}, failed: ${failed.length})';
}

/// 資料清理服務（DATABASE_DESIGN.md §4.3）：單一交易硬刪除超過保留期的
/// 軟刪除資料，**commit 後**才刪除已無引用的實體檔案。
///
/// App 啟動時的自動清理與設定頁的手動清理共用本服務。
class MaintenanceService {
  /// 建立清理服務（注入資料庫、最近刪除 repository、時鐘與檔案清理服務）。
  MaintenanceService({
    required AppDatabase database,
    required TrashRepository trashRepository,
    required Clock clock,
    MediaFileCleanupService fileCleanupService =
        const MediaFileCleanupService(),
  }) : this._(database, trashRepository, clock, fileCleanupService);

  MaintenanceService._(
    this._database,
    this._trashRepository,
    this._clock,
    this._fileCleanupService,
  );

  final AppDatabase _database;
  final TrashRepository _trashRepository;
  final Clock _clock;
  final MediaFileCleanupService _fileCleanupService;

  /// 執行一次清理：`purgeExpired` → 交易 commit 後 `cleanup`
  /// （只處理 purge 回報的路徑）。
  ///
  /// 失敗不吞：`purgeExpired` 拋出的例外（例如保留政策的 [StateError]，
  /// 交易已回滾）原樣向上傳播，此時**不刪任何檔案**——交易未 commit 前
  /// 不碰實體檔案，避免回滾後檔案已被刪。檔案層級的失敗不拋例外，逐一
  /// 記錄在 [MaintenanceSummary.failed]。
  Future<MaintenanceSummary> purgeAndClean(
    Directory baseDir, {
    required MaintenanceTrigger trigger,
  }) async {
    final DateTime ranAt = _clock.now();
    final PurgeResult purge = await _trashRepository.purgeExpired();
    final FileCleanupResult cleanup = await _fileCleanupService.cleanup(
      _database,
      baseDir,
      purge.relativePaths,
    );
    return MaintenanceSummary(
      trigger: trigger,
      ranAt: ranAt,
      purge: purge,
      deletedFiles: cleanup.deleted,
      keptReferenced: cleanup.keptReferenced,
      missingFiles: cleanup.missing,
      failed: cleanup.failed,
    );
  }
}

/// 媒體檔案根目錄（App 私有目錄）：`media.file_path`／`thumb_path`／
/// `original_path` 與 `nodes.background_image_path` 皆相對於此。
/// 正式環境為 `getApplicationDocumentsDirectory()`；測試覆寫為暫存目錄。
final mediaBaseDirectoryProvider = FutureProvider<Directory>((Ref ref) {
  return getApplicationDocumentsDirectory();
});

/// 清理服務（注入資料庫、最近刪除 repository 與時鐘）。
final maintenanceServiceProvider = Provider<MaintenanceService>((Ref ref) {
  return MaintenanceService(
    database: ref.watch(databaseProvider),
    trashRepository: ref.watch(trashRepositoryProvider),
    clock: ref.watch(clockProvider),
  );
});

/// 最近一次資料清理的結果（`null` = 尚未執行）。
///
/// * 初始：`AsyncData(null)`。
/// * 執行中：`AsyncLoading`（設定頁顯示「清理中」）。
/// * 成功：`AsyncData(summary)`——無論是啟動時自動或手動執行。
/// * 手動執行失敗：`AsyncError`（UI 以 `ref.listen` 呈現 SnackBar）。
/// * 啟動自動執行失敗：同樣轉為 `AsyncError`（設定頁「上次清理未完成」
///   副標題覆蓋自動與手動兩種來源），例外另經 [FlutterError.reportError]
///   上報（library: `maintenance`）；本方法**不拋出、不崩潰**，不阻塞啟動。
final lastMaintenanceProvider =
    AsyncNotifierProvider<MaintenanceNotifier, MaintenanceSummary?>(
      MaintenanceNotifier.new,
    );

final class MaintenanceNotifier extends AsyncNotifier<MaintenanceSummary?> {
  /// 啟動清理是否已觸發過（每個 ProviderContainer 生命週期僅一次）。
  bool _startupRunStarted = false;

  /// 尚未執行過任何清理。
  @override
  MaintenanceSummary? build() => null;

  /// App 啟動時自動執行一次（由 App 根元件初始化時呼叫，背景執行、
  /// 不阻塞 UI）。重複呼叫為 no-op。
  ///
  /// 失敗不拋出：state 轉為 [AsyncError]（與手動清理失敗一致，使設定頁
  /// 「上次清理未完成」副標題覆蓋兩種來源），例外另經
  /// [FlutterError.reportError] 上報（library: `maintenance`）。
  Future<void> runAtStartup() async {
    if (_startupRunStarted) {
      return;
    }
    _startupRunStarted = true;
    state = const AsyncLoading<MaintenanceSummary?>();
    try {
      final MaintenanceSummary summary = await _purgeAndClean(
        MaintenanceTrigger.startup,
      );
      state = AsyncData<MaintenanceSummary?>(summary);
    } catch (error, stackTrace) {
      if (state.isLoading) {
        state = AsyncError<MaintenanceSummary?>(error, stackTrace);
      }
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'maintenance',
          context: ErrorDescription('啟動時自動清理失敗（已略過，不影響 App）'),
        ),
      );
    }
  }

  /// 設定頁「立即執行」。成功回傳結果摘要；失敗回傳 null（state 已轉為
  /// AsyncError，例外並經 [FlutterError.reportError] 上報）。
  Future<MaintenanceSummary?> runManually() async {
    state = const AsyncLoading<MaintenanceSummary?>();
    try {
      final MaintenanceSummary summary = await _purgeAndClean(
        MaintenanceTrigger.manual,
      );
      state = AsyncData<MaintenanceSummary?>(summary);
      return summary;
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'maintenance',
          context: ErrorDescription('手動清理失敗（state 已轉為 AsyncError）'),
        ),
      );
      state = AsyncError<MaintenanceSummary?>(error, stackTrace);
      return null;
    }
  }

  Future<MaintenanceSummary> _purgeAndClean(MaintenanceTrigger trigger) async {
    final Directory baseDir = await ref.read(mediaBaseDirectoryProvider.future);
    return ref
        .read(maintenanceServiceProvider)
        .purgeAndClean(baseDir, trigger: trigger);
  }
}

/// 把清理動作拋出的例外轉為使用者可讀的訊息（不靜默）。
///
/// [StateError] 為 `purgeExpired` 的保留政策（過期節點下仍有作用中或
/// 未滿保留期的資料）：交易已回滾、資料與檔案皆未變更。
String maintenanceErrorMessage(Object error) {
  if (error is StateError) {
    return '清理已取消：資料狀態與保留政策不一致，本次未變更任何資料';
  }
  return '清理失敗，請再試一次';
}

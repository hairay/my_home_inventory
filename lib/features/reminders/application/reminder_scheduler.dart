/// 每日彙整通知的排程器（PRD v1.3「每日彙整到期推播＋重開機排程恢復」）。
///
/// 呼叫時機（重排＝即時，單機離線 App 的資料變更僅來自本 App）：
///
/// * App 啟動（`lib/app/app.dart` initState 啟動流程）
/// * 回前景（跨午夜後「今天」與通知內容、觸發日更新）
/// * 提醒設定變更（`reminderSettingsProvider` 的 `ref.listen`）
/// * 裝置重開機後（Android `BootReceiver` → 背景引擎 `bootReschedulerMain`）
///
/// 依賴皆為注入：時鐘、物品 repository、提醒設定讀取函式與通知服務，
/// 測試以假件替換。plugin 呼叫集中在 `NotificationService` 實作內，
/// 本類別只負責「讀設定 → 組彙整 → 排程／取消」的流程。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/interfaces/notification_service.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/core/utils/calendar_date.dart';
import 'package:my_home_inventory/core/utils/clock.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';
import 'package:my_home_inventory/features/items/data/item_repository_providers.dart';
import 'package:my_home_inventory/features/items/domain/due_card.dart';
import 'package:my_home_inventory/features/items/domain/due_card_classifier.dart';
import 'package:my_home_inventory/features/items/domain/item_repository.dart';
import 'package:my_home_inventory/core/interfaces/digest_summary.dart';
import 'package:my_home_inventory/features/reminders/domain/digest_composer.dart';
import 'package:my_home_inventory/features/reminders/domain/next_fire_time.dart';

/// 提醒設定的讀取函式（正式環境讀 `reminderSettingsProvider` 的偏好值；
/// 測試注入假讀取）。
typedef ReminderSettingsReader = Future<ReminderSettings> Function();

/// 每日彙整通知排程器。
final class ReminderScheduler {
  /// 建立排程器（依賴皆注入）。
  ReminderScheduler({
    required Clock clock,
    required ItemRepository itemRepository,
    required ReminderSettingsReader readSettings,
    required NotificationService notificationService,
  }) : this._(clock, itemRepository, readSettings, notificationService);

  ReminderScheduler._(
    this._clock,
    this._itemRepository,
    this._readSettings,
    this._notificationService,
  );

  final Clock _clock;
  final ItemRepository _itemRepository;
  final ReminderSettingsReader _readSettings;
  final NotificationService _notificationService;

  /// 依當前設定與待辦資料重排每日彙整通知：
  ///
  /// * 設定未啟用 → `cancelAll`（不留排程），不排程。
  /// * 設定已啟用 → 以 `watchDueLotCandidates(today).first`＋
  ///   `classifyDueLots`＋`watchLowStockItems().first` 組
  ///   [DigestSummary]（`composeDigest`），再 `scheduleDailyReminder`
  ///   （通知內容即排程時的彙整摘要）。
  ///
  /// 錯誤處理：**不吞**——任何例外先經 [FlutterError.reportError]
  /// （library: `reminder_scheduler`）上報後**重新拋出**給呼叫端；
  /// App 層（`lib/app/app.dart`）吸收以避免未處理例外造成崩潰。
  Future<void> ensureReminderScheduled() async {
    try {
      await _ensureReminderScheduled();
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'reminder_scheduler',
          context: ErrorDescription('每日提醒重排失敗（重新拋出給呼叫端吸收）'),
        ),
      );
      rethrow;
    }
  }

  /// 請求通知權限（設定頁開啟提醒時使用）。集中於 scheduler，
  /// 讓 UI 不直接呼叫 `NotificationService`（分層規則：Widget → application）。
  Future<bool> requestPermission() {
    return _notificationService.requestPermission();
  }

  Future<void> _ensureReminderScheduled() async {
    final ReminderSettings settings = await _readSettings();
    if (!settings.enabled) {
      await _notificationService.cancelAll();
      return;
    }
    // 「今天」與 home_providers 的 todayProvider 同一語意（本地日曆日）。
    final DateTime today = calendarDate(_clock.now());
    final List<DueLotCandidate> candidates = await _itemRepository
        .watchDueLotCandidates(todayIso: formatIsoDate(today))
        .first;
    final List<DueLotCard> dueLots = classifyDueLots(candidates, now: today);
    final List<LowStockItem> lowStockItems = await _itemRepository
        .watchLowStockItems()
        .first;
    final DigestSummary digest = composeDigest(
      dueLots: dueLots,
      lowStockItems: lowStockItems,
    );
    await _notificationService.scheduleDailyReminder(settings, digest);
  }
}

/// 每日彙整通知排程器（依賴經各 provider 注入）。
///
/// `readSettings` 先讀 `reminderSettingsProvider` **已提交的 state**：
/// 設定變更的 `ref.listen` 於 state 通知期間同步觸發重排，此時
/// `.future` 在 Riverpod 3 仍解析為變更前的值（已實測），直接 await
/// `.future` 會以舊設定排程；載入中（value 為 null）或載入失敗時才
/// await `.future`（後者會重現載入結果或拋出載入例外，交由呼叫端上報）。
final reminderSchedulerProvider = Provider<ReminderScheduler>((Ref ref) {
  return ReminderScheduler(
    clock: ref.watch(clockProvider),
    itemRepository: ref.watch(itemRepositoryProvider),
    readSettings: () async {
      final ReminderSettings? value = ref.read(reminderSettingsProvider).value;
      if (value != null) {
        return value;
      }
      return ref.read(reminderSettingsProvider.future);
    },
    notificationService: ref.watch(notificationServiceProvider),
  );
});

/// 提醒設定頁顯示的「下次提醒時間」（`null` = 設定未載入或已關閉）。
///
/// 以注入時鐘與當前設定即時計算（`nextFireTime`）；提醒時間或開關
/// 變更時隨 `reminderSettingsProvider` 重建。
final nextReminderFireTimeProvider = Provider<DateTime?>((Ref ref) {
  final ReminderSettings? settings = ref.watch(reminderSettingsProvider).value;
  if (settings == null || !settings.enabled) {
    return null;
  }
  return nextFireTime(
    now: ref.watch(clockProvider).now(),
    hour: settings.hour,
    minute: settings.minute,
  );
});

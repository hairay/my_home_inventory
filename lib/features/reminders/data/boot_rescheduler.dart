/// 開機重排每日提醒（Android `BootReceiver` 的 Dart entrypoint）。
///
/// 裝置重開機會清除所有已排程的 AlarmManager 鬧鐘。Android 端
/// `android/app/src/main/kotlin/com/hairay/my_home_inventory/BootReceiver.kt`
/// 在收到 BOOT_COMPLETED 時建立背景 FlutterEngine，執行本檔的
/// `bootReschedulerMain`（library URI 與函式名對應
/// `DartExecutor.DartEntrypoint` 的 3 參數建構）；iOS 的日曆式重複
/// 通知由系統持久保存，不需開機流程。
///
/// 結構：
///
/// * `bootReschedulerMain`：headless 環境的組裝層（ProviderContainer
///   組出真實依賴），**無法以單元測試驗證**（見已知限制）。
/// * `runBootReschedule`：可注入依賴的核心邏輯，單元測試以假件
///   （in-memory DB 的 repository、假 NotificationService、FixedClock）
///   覆蓋啟用／未啟用／DB 失敗三種情境。
///
/// Dart 重排完成後經 `kBootReschedulerChannel` 呼叫 `endExecution`，
/// Android 端才銷毀引擎並結束 `goAsync()` 的 broadcast 生命週期
/// （通道名與方法名與 Kotlin 側常數一一對應，跨語言無法單一來源，
/// 修改時必須同步）。
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/interfaces/notification_service.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/core/utils/clock.dart';
import 'package:my_home_inventory/features/items/data/item_repository_providers.dart';
import 'package:my_home_inventory/features/items/domain/item_repository.dart';
import 'package:my_home_inventory/features/reminders/application/reminder_scheduler.dart';

/// Dart → Android 回報「重排完成、可銷毀引擎」的 method channel。
const String kBootReschedulerChannel = 'my_home_inventory/boot_rescheduler';

/// [kBootReschedulerChannel] 上「結束執行」的方法名。
const String kBootReschedulerFinishMethod = 'endExecution';

/// 開機背景引擎的 Dart entrypoint（與 Kotlin 側
/// `BootReceiver.kBootReschedulerEntrypoint` 對應）。組裝真實依賴後
/// 委派 [runBootReschedule]；任何失敗皆上報、不讓背景程序崩潰。
@pragma('vm:entry-point')
Future<void> bootReschedulerMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  final ProviderContainer container = ProviderContainer();
  try {
    final NotificationService notifications = container.read(
      notificationServiceProvider,
    );
    await notifications.ensureInitialized();
    await runBootReschedule(
      clock: container.read(clockProvider),
      readSettings: () => container.read(reminderSettingsProvider.future),
      itemRepository: container.read(itemRepositoryProvider),
      notificationService: notifications,
    );
  } catch (error, stackTrace) {
    // runBootReschedule 內部已於 ReminderScheduler 上報一次；此處再對
    // 組裝層（container 讀取、ensureInitialized）的失敗上報，確保背景
    // 程序中任何錯誤皆可見且不崩潰。
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'boot_rescheduler',
        context: ErrorDescription('開機重排每日提醒失敗（略過，不影響裝置開機）'),
      ),
    );
  } finally {
    // 關閉資料庫與 provider 容器；dispose 失敗仍上報但不中斷，確保
    // endExecution 一定送達（否則 Kotlin 端引擎與 broadcast 生命週期
    // 只能靠看門狗回收）。
    try {
      container.dispose();
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'boot_rescheduler',
          context: ErrorDescription('關閉開機重排的 provider 容器失敗（略過，續行回報結束）'),
        ),
      );
    }
    try {
      await const MethodChannel(kBootReschedulerChannel)
          .invokeMethod<void>(kBootReschedulerFinishMethod);
    } catch (error, stackTrace) {
      // 引擎銷毀前的回報失敗（如 Kotlin 端 handler 未註冊）：上報後
      // 交由 Kotlin 端 8 秒看門狗回收，不無限掛住背景引擎。
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'boot_rescheduler',
          context: ErrorDescription('回報開機重排完成失敗（由 Kotlin 端看門狗回收）'),
        ),
      );
    }
  }
}

/// 開機重排的核心邏輯（依賴可注入，單元測試以假件覆蓋）。
///
/// 行為與 `ReminderScheduler.ensureReminderScheduled` 相同：未啟用 →
/// `cancelAll`；啟用 → 組彙整摘要後排程。錯誤不吞（由 scheduler 上報
/// 並重新拋出，`bootReschedulerMain` 吸收）。
@visibleForTesting
Future<void> runBootReschedule({
  required Clock clock,
  required Future<ReminderSettings> Function() readSettings,
  required ItemRepository itemRepository,
  required NotificationService notificationService,
}) {
  return ReminderScheduler(
    clock: clock,
    itemRepository: itemRepository,
    readSettings: readSettings,
    notificationService: notificationService,
  ).ensureReminderScheduled();
}

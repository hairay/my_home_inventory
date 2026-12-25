import 'package:my_home_inventory/core/interfaces/digest_summary.dart';
import 'package:my_home_inventory/core/interfaces/notification_service.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';

/// 記錄呼叫的假 [NotificationService]（單元與 Widget 測試共用；正式
/// 測試環境不觸碰 flutter_local_notifications 的 platform channel）。
///
/// * [permissionGranted] 控制 `requestPermission` 的回傳值。
/// * [initError]／[scheduleError] 非 null 時對應方法一律拋出該例外
///   （模擬通知服務失敗）。
final class FakeNotificationService implements NotificationService {
  int ensureInitializedCalls = 0;
  int permissionRequests = 0;
  int scheduleCalls = 0;
  int cancelAllCalls = 0;
  bool permissionGranted = true;
  Object? initError;
  Object? scheduleError;

  /// 每次排程的參數（設定與彙整摘要，順序保留）。
  final List<ReminderSettings> scheduledSettings = <ReminderSettings>[];
  final List<DigestSummary> scheduledDigests = <DigestSummary>[];

  /// 立即顯示的彙整摘要。
  final List<DigestSummary> shownDigests = <DigestSummary>[];

  @override
  Future<void> ensureInitialized() async {
    ensureInitializedCalls++;
    final Object? error = initError;
    if (error != null) {
      throw error;
    }
  }

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return permissionGranted;
  }

  @override
  Future<void> scheduleDailyReminder(
    ReminderSettings settings,
    DigestSummary digest,
  ) async {
    scheduleCalls++;
    final Object? error = scheduleError;
    if (error != null) {
      throw error;
    }
    scheduledSettings.add(settings);
    scheduledDigests.add(digest);
  }

  @override
  Future<void> showDailyDigest(DigestSummary digest) async {
    shownDigests.add(digest);
  }

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
  }
}

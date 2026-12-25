import 'package:my_home_inventory/core/interfaces/digest_summary.dart';
import 'package:my_home_inventory/core/interfaces/notification_service.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';

/// P2-0 的預設 [NotificationService]：所有操作皆為無副作用的佔位實作。
///
/// 真正的權限請求、每日彙整顯示與重開機排程恢復將於 P2-7 以
/// `flutter_local_notifications` 實作替換。
class NoopNotificationService implements NotificationService {
  const NoopNotificationService();

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> showDailyDigest(DigestSummary digest) async {}

  @override
  Future<void> scheduleDailyReminder(
    ReminderSettings settings,
    DigestSummary digest,
  ) async {}

  @override
  Future<void> cancelAll() async {}
}

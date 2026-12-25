import 'package:my_home_inventory/core/interfaces/digest_summary.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';

/// 通知能力的抽象介面（Guardrails §2.6：嚴禁將 UI 與原生套件綁死）。
///
/// P2-0 以 [NoopNotificationService] 作為預設實作；P2-7 才以
/// `flutter_local_notifications` 提供真正的排程與權限處理。
abstract class NotificationService {
  /// 向使用者請求顯示通知的權限；回傳是否已獲允許。
  Future<bool> requestPermission();

  /// 立即顯示每日彙整通知（過期／快到期／低庫存摘要）。
  Future<void> showDailyDigest(DigestSummary digest);

  /// 依 [settings] 排定每日提醒，並以 [digest] 作為通知內容摘要。
  Future<void> scheduleDailyReminder(
    ReminderSettings settings,
    DigestSummary digest,
  );

  /// 取消本 App 的所有已排程／已顯示通知。
  Future<void> cancelAll();
}

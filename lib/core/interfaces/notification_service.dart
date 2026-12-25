import 'package:my_home_inventory/core/interfaces/digest_summary.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';

/// 通知能力的抽象介面（Guardrails §2.6：嚴禁將 UI 與原生套件綁死）。
///
/// P2-7 起由 `FlutterLocalNotificationService`（`flutter_local_notifications`）
/// 提供真正的排程與權限處理；所有 plugin 呼叫集中在該實作內。
abstract class NotificationService {
  /// 初始化通知外掛與時區資料（冪等；重複呼叫不重跑）。
  ///
  /// 必須在任何權限請求／排程／顯示之前呼叫；失敗時例外向上拋出，
  /// 由呼叫端上報（不靜默）。
  Future<void> ensureInitialized();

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

/// [NotificationService] 的真實實作（P2-7，取代 Noop 佔位）：
/// 以 `flutter_local_notifications` 提供 Android／iOS 的每日彙整通知。
///
/// * **單一通知**：全 App 只排 1 則每日重複通知
///   （[kDailyDigestNotificationId]），天然不會觸及 OS 排程上限。
/// * **內容於排程時計算**：App 啟動、回前景、提醒設定變更時由
///   `ReminderScheduler` 重排；單機離線 App 的資料變更僅來自本 App，
///   重排等效於即時。
/// * **非精確鬧鐘**：Android 使用 `AndroidScheduleMode.inexactAllowWhileIdle`
///   （不申請 `SCHEDULE_EXACT_ALARM`／`USE_EXACT_ALARM`）；重開機恢復由
///   Android 的 `BootReceiver`（背景引擎重跑 `bootReschedulerMain`）處理，
///   iOS 的日曆式重複通知（`matchDateTimeComponents: time`）由系統持久
///   保存，不需接收器。
/// * 所有 plugin 呼叫集中於本檔；單元測試不觸碰 plugin（排程與文案
///   邏輯在 `ReminderScheduler`／reminders domain 測試）。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'package:my_home_inventory/core/interfaces/digest_summary.dart';
import 'package:my_home_inventory/core/interfaces/notification_service.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/utils/clock.dart';
import 'package:my_home_inventory/features/reminders/domain/digest_text.dart';
import 'package:my_home_inventory/features/reminders/domain/next_fire_time.dart';

/// 每日彙整通知的單一 notification id。
const int kDailyDigestNotificationId = 1;

/// 每日彙整通知的 Android 通知頻道 id（Android 8+ 顯示通知需建立頻道）。
const String kDailyDigestChannelId = 'daily_digest';

/// 每日彙整通知的 Android 通知頻道名稱（顯示於系統通知設定）。
const String kDailyDigestChannelName = '每日效期彙整';

final class FlutterLocalNotificationService implements NotificationService {
  /// 建立服務；[clock] 供排程時計算下次觸發時刻（測試注入固定時鐘，
  /// 正式環境為 [SystemClock]）。[plugin] 僅供測試替換，預設為真實外掛。
  FlutterLocalNotificationService({
    Clock clock = const SystemClock(),
    @visibleForTesting FlutterLocalNotificationsPlugin? plugin,
  }) : this._(clock, plugin ?? FlutterLocalNotificationsPlugin());

  FlutterLocalNotificationService._(this._clock, this._plugin);

  final Clock _clock;
  final FlutterLocalNotificationsPlugin _plugin;

  /// 冪等旗標：`ensureInitialized` 重複呼叫不重跑 plugin 與時區初始化。
  bool _initialized = false;

  /// Android 通知的預設圖示（未帶副檔名的資源名；使用 App 啟動圖示）。
  static const String _kDefaultIcon = 'ic_launcher';

  /// 通知細節：單一共用頻道（每日彙整），預設重要性／優先序。
  NotificationDetails get _notificationDetails => const NotificationDetails(
    android: AndroidNotificationDetails(
      kDailyDigestChannelId,
      kDailyDigestChannelName,
      channelDescription: '每天固定時間推送的到期與低庫存彙整',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    ),
    iOS: DarwinNotificationDetails(),
  );

  @override
  Future<void> ensureInitialized() async {
    if (_initialized) {
      return;
    }
    // 時區資料庫與裝置時區：排程使用 tz（IANA）時間，需先初始化。
    final TimezoneInfo localTimezone = await FlutterTimezone.getLocalTimezone();
    tzdata.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation(localTimezone.identifier));
    // iOS 的權限不在 initialize 時請求：由 requestPermission 依「已啟用
    // 提醒」的情境明確請求，避免 App 一啟動即彈跳權限對話框。
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings(_kDefaultIcon),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestSoundPermission: false,
          requestBadgePermission: false,
        ),
      ),
    );
    _initialized = true;
  }

  @override
  Future<bool> requestPermission() async {
    await ensureInitialized();
    if (Platform.isAndroid) {
      final AndroidFlutterLocalNotificationsPlugin? android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      // 已授權（或 Android 12 以下系統預設允許）→ 直接回 true，
      // 不重複觸發權限對話框（避免每次啟動彈跳）。
      final bool? enabled = await android?.areNotificationsEnabled();
      if (enabled == true) {
        return true;
      }
      // Android 13+ 的 POST_NOTIFICATIONS 執行期權限請求；使用者先前
      // 兩次拒絕後系統不再詢問，直接回傳 false。
      final bool? granted = await android?.requestNotificationsPermission();
      return granted ?? false;
    }
    if (Platform.isIOS) {
      final IOSFlutterLocalNotificationsPlugin? ios = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      // iOS 的系統對話框只會出現一次；已回應過即回報現況、不重複請求。
      final NotificationsEnabledOptions? current = await ios
          ?.checkPermissions();
      if (current != null && current.isEnabled) {
        return true;
      }
      final bool? granted = await ios?.requestPermissions(
        alert: true,
        sound: true,
      );
      return granted ?? false;
    }
    // 其他平台（測試環境、桌面）無通知權限模型，視為已授權。
    return true;
  }

  @override
  Future<void> scheduleDailyReminder(
    ReminderSettings settings,
    DigestSummary digest,
  ) async {
    await ensureInitialized();
    await _plugin.cancelAll();
    // 契約：全 App 目前僅單一通知 id（kDailyDigestNotificationId）；未來
    // 新增第二種通知 id 時此處必須改為 cancel(id)（僅取消每日彙整），
    // 否則會連帶取消其他通知。
    final DateTime fire = nextFireTime(
      now: _clock.now(),
      hour: settings.hour,
      minute: settings.minute,
    );
    // 每日重複（只比對時:分）：Android 由 AlarmManager 以非精確鬧鐘於
    // 設定時刻觸發並依 matchDateTimeComponents 隔日重複；iOS 為日曆式
    // 重複通知、由系統保存（重開機不需重排）。內容（digest）即排程時
    // 計算的彙整摘要。
    await _plugin.zonedSchedule(
      id: kDailyDigestNotificationId,
      title: kDailyDigestTitle,
      body: digestBody(digest),
      scheduledDate: tz.TZDateTime.from(fire, tz.local),
      notificationDetails: _notificationDetails,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  @override
  Future<void> showDailyDigest(DigestSummary digest) async {
    await ensureInitialized();
    // 立即顯示（除錯／未來手動觸發用；正式流程走排程通知）。
    await _plugin.show(
      id: kDailyDigestNotificationId,
      title: kDailyDigestTitle,
      body: digestBody(digest),
      notificationDetails: _notificationDetails,
    );
  }

  @override
  Future<void> cancelAll() async {
    await _plugin.cancelAll();
  }
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/app/router.dart';
import 'package:my_home_inventory/core/interfaces/notification_service.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/features/home/application/home_providers.dart';
import 'package:my_home_inventory/features/reminders/application/reminder_scheduler.dart'
    show reminderSchedulerProvider;
import 'package:my_home_inventory/features/search/application/search_providers.dart'
    show searchResultsProvider;
import 'package:my_home_inventory/features/settings/application/maintenance_provider.dart'
    show lastMaintenanceProvider;

/// App 根元件：MaterialApp.router + zh-TW 本地化 + Material 3（teal seed）。
///
/// 本地化使用 material_ui 的 `GlobalMaterialLocalizations.delegates`，
/// 同時涵蓋 Material／Widgets／Cupertino 三組委派（Flutter 3.47 起此三類
/// 由 material_ui／cupertino_ui 提供，flutter_localizations 內同名類別已
/// 標記 deprecated）。
///
/// 另以 [AppLifecycleListener] 監聽回前景事件：App 跨午夜仍存活時
/// `todayProvider` 的「今天」已過期，回前景即重新計算（連帶重建
/// `dueLotCardsProvider`）並刷新 `lowStockItemsProvider`，使待辦卡片
/// 分類與「明天再提醒」以新的日期推算（`snoozeTomorrow` 經
/// `ref.read(todayProvider)` 取得新值）；同時重排每日彙整通知
/// （跨午夜後通知內容與觸發日隨新資料更新）。
///
/// 啟動時另於背景自動執行一次資料清理（`lastMaintenanceProvider`，
/// DATABASE_DESIGN.md §4.3）與每日提醒同步（初始化通知服務 → 已啟用時
/// 請求權限 → 重排；P2-7）：不阻塞 UI，失敗只上報不崩潰。
final class MyHomeInventoryApp extends ConsumerStatefulWidget {
  const MyHomeInventoryApp({super.key});

  @override
  ConsumerState<MyHomeInventoryApp> createState() => _MyHomeInventoryAppState();
}

final class _MyHomeInventoryAppState extends ConsumerState<MyHomeInventoryApp> {
  /// 生命週期監聽器（initState 建立、dispose 釋放）。
  AppLifecycleListener? _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(onResume: _onResumed);
    // 啟動流程延後到首幀建構之後（microtask），避免在建構期間變更
    // provider 狀態；各步驟自行吸收失敗（僅上報），此處不 await。
    unawaited(Future<void>.microtask(_runStartupTasks));
  }

  /// App 啟動流程：資料清理 → 通知服務初始化 →（已啟用時）權限請求 →
  /// 重排每日彙整通知。
  Future<void> _runStartupTasks() async {
    // microtask 執行時根元件可能已卸載（極短生命週期），不得再讀取 ref。
    if (!mounted) {
      return;
    }
    await ref.read(lastMaintenanceProvider.notifier).runAtStartup();
    await _syncReminderOnStartup();
  }

  /// 啟動時的提醒同步：通知服務初始化 → 設定已啟用時請求通知權限
  /// （`requestPermission` 內部先查詢現況，已授權時不重複彈跳）→
  /// 重排每日彙整通知。首次排程由此涵蓋，`ref.listen` 只處理其後的
  /// 設定變更。
  Future<void> _syncReminderOnStartup() async {
    if (!mounted) {
      return;
    }
    final NotificationService notifications = ref.read(
      notificationServiceProvider,
    );
    try {
      await notifications.ensureInitialized();
    } catch (error, stackTrace) {
      // 通知初始化失敗（如平台通道不可用）：上報並略過本次同步，App
      // 不崩潰；下次啟動／回前景會再嘗試。
      _reportReminderSyncError(error, stackTrace, '通知服務初始化失敗，略過本次提醒同步');
      return;
    }
    if (!mounted) {
      return;
    }
    final ReminderSettings? settings = await _loadReminderSettingsSafe();
    if (!mounted || settings == null) {
      return;
    }
    if (settings.enabled) {
      try {
        await notifications.requestPermission();
      } catch (error, stackTrace) {
        // 權限請求失敗仍繼續排程：未授權時通知靜默無害，授權後即可顯示。
        _reportReminderSyncError(error, stackTrace, '請求通知權限失敗（仍嘗試排程）');
      }
    }
    await _rescheduleReminder();
  }

  /// 讀取提醒設定；載入失敗時上報並回傳 null（呼叫端略過本次同步）。
  Future<ReminderSettings?> _loadReminderSettingsSafe() async {
    try {
      return await ref.read(reminderSettingsProvider.future);
    } catch (error, stackTrace) {
      // 設定載入失敗：無法判斷啟用狀態，略過權限請求與排程（上報）。
      _reportReminderSyncError(error, stackTrace, '讀取提醒設定失敗，略過提醒同步');
      return null;
    }
  }

  /// 重排每日彙整通知（啟動／回前景／設定變更共用）。
  ///
  /// `ensureReminderScheduled` 內部已以 library `reminder_scheduler`
  /// 上報並重新拋出；此處吸收例外，避免未處理的 async 錯誤造成崩潰。
  Future<void> _rescheduleReminder() async {
    if (!mounted) {
      return;
    }
    try {
      await ref.read(reminderSchedulerProvider).ensureReminderScheduled();
    } catch (error) {
      // 已由 ReminderScheduler 上報（library: reminder_scheduler），吸收。
    }
  }

  void _reportReminderSyncError(
    Object error,
    StackTrace stackTrace,
    String context,
  ) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'reminder_sync',
        context: ErrorDescription(context),
      ),
    );
  }

  /// 回前景：「今天」可能已改變（跨午夜），重新計算日期相關 provider。
  /// 搜尋結果的「今天」同源，一併失效重算（到期狀態篩選與徽章隨新日期
  /// 判定）。每日彙整通知亦重排（觸發日與內容隨新「今天」更新）。
  void _onResumed() {
    ref.invalidate(todayProvider);
    ref.invalidate(lowStockItemsProvider);
    ref.invalidate(searchResultsProvider);
    unawaited(Future<void>.microtask(_rescheduleReminder));
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 提醒設定變更（開關／時間）→ 重排每日彙整通知。設定「首次載入
    // 完成」不在此重排（啟動流程已涵蓋）：僅在先前已有值（使用者變更）
    // 時觸發。排程失敗已於 ReminderScheduler 上報，經 _rescheduleReminder
    // 吸收，不在 build 內拋出。
    ref.listen<AsyncValue<ReminderSettings>>(reminderSettingsProvider, (
      AsyncValue<ReminderSettings>? previous,
      AsyncValue<ReminderSettings> next,
    ) {
      if (previous?.hasValue != true) {
        return;
      }
      // 直接呼叫（不在 build 內；listener 於 state 通知期間同步觸發）。
      // 不可包 Future.microtask：探針實測該 microtask 於通知期間排程後
      // 未被執行。
      unawaited(_rescheduleReminder());
    });
    return MaterialApp.router(
      title: '居家物品與效期管理',
      routerConfig: ref.watch(routerProvider),
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      locale: const Locale('zh', 'TW'),
      supportedLocales: const <Locale>[Locale('zh', 'TW')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
    );
  }
}

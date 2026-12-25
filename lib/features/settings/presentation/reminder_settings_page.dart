import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/features/reminders/application/reminder_scheduler.dart'
    show nextReminderFireTimeProvider, reminderSchedulerProvider;
import 'package:my_home_inventory/features/settings/presentation/settings_labels.dart';

/// 到期提醒規則設定頁（`/settings/reminders`，PRD v1.3 §3-8）。
///
/// * 開關與時間選擇皆**即時儲存**（`reminderSettingsProvider.set`：先更新
///   state 再持久化）。開關的持久化失敗經 [FlutterError.reportError]
///   上報（library: `reminder_sync`）並顯示失敗 SnackBar，不上拋給
///   void 回呼；時間選擇的持久化失敗例外向上拋出，不靜默吞錯。
/// * 開啟提醒時先請求通知權限（經 [reminderSchedulerProvider]，UI 不直接
///   呼叫通知服務）：拒絕 → SnackBar 說明如何在系統設定開啟，仍允許
///   儲存設定。排程本身由 App 層對設定變更的監聽觸發（同樣經 scheduler）。
/// * 顯示下次提醒時間（`nextFireTime`，`YYYY/MM/DD HH:mm`）。
final class ReminderSettingsPage extends ConsumerWidget {
  const ReminderSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<ReminderSettings> settingsAsync = ref.watch(
      reminderSettingsProvider,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('到期提醒')),
      body: settingsAsync.when(
        loading: () => const Center(
          child: CircularProgressIndicator(key: Key('reminder_loading')),
        ),
        error: (Object error, StackTrace stackTrace) => const Center(
          child: Text('載入提醒設定失敗，請返回後再試', key: Key('reminder_error')),
        ),
        data: (ReminderSettings settings) => ListView(
          key: const Key('reminder_settings_list'),
          children: <Widget>[
            SwitchListTile(
              key: const Key('reminder_enabled_switch'),
              title: const Text('每日到期彙整'),
              subtitle: Text(
                settings.enabled ? '每日 ${settings.timeLabel} 推送到期彙整' : '已關閉',
              ),
              value: settings.enabled,
              onChanged: (bool value) => _toggle(context, ref, settings, value),
            ),
            ListTile(
              key: const Key('reminder_time_tile'),
              leading: const Icon(Icons.schedule),
              title: const Text('提醒時間'),
              subtitle: Text(settings.timeLabel),
              // 關閉提醒時不可選時間（設定仍保留，重新開啟即沿用）。
              enabled: settings.enabled,
              onTap: () => _pickTime(context, ref, settings),
            ),
            ListTile(
              key: const Key('reminder_next_fire_tile'),
              leading: const Icon(Icons.notifications_active_outlined),
              title: const Text('下次提醒'),
              subtitle: Text(
                reminderNextFireLabel(ref.watch(nextReminderFireTimeProvider)),
              ),
              // 關閉提醒時無下次時間可顯示。
              enabled: settings.enabled,
            ),
            const ListTile(
              key: Key('reminder_note'),
              leading: Icon(Icons.info_outline),
              title: Text('說明'),
              subtitle: Text(
                '開啟後，每天會於設定的時間推送到期彙整'
                '（已過期、快到期、低庫存）；當天沒有待辦時通知內容會顯示'
                '「今天沒有待辦項目」。裝置重開機後會自動恢復排程，'
                '通知時間為非精確鬧鐘，可能與設定時間有數分鐘內的誤差。',
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 切換開關：開啟時先請求通知權限（拒絕 → SnackBar 說明如何於系統
  /// 設定開啟），無論成敗皆儲存設定（排程由 App 層監聽設定變更觸發）。
  ///
  /// 權限請求拋出的例外（平台通道失敗等）經 [FlutterError.reportError]
  /// 上報後視同未授權，不阻擋設定儲存。`set` 的持久化失敗由
  /// [_persistSettings] 上報（不上拋給 void 回呼），[_toggle] 顯示提示。
  Future<void> _toggle(
    BuildContext context,
    WidgetRef ref,
    ReminderSettings settings,
    bool enable,
  ) async {
    final bool saved;
    if (enable) {
      bool granted = false;
      try {
        granted = await ref.read(reminderSchedulerProvider).requestPermission();
      } catch (error, stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'reminder_settings',
            context: ErrorDescription('請求通知權限失敗（視同未授權，仍儲存設定）'),
          ),
        );
      }
      saved = await _persistSettings(ref, settings.copyWith(enabled: true));
      if (!granted && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            key: Key('reminder_permission_denied_snackbar'),
            content: Text(
              '通知權限未開啟，提醒將無法顯示：請至系統設定的'
              '應用程式通知設定允許通知',
            ),
          ),
        );
      }
    } else {
      saved = await _persistSettings(ref, settings.copyWith(enabled: false));
    }
    if (!saved && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          key: Key('reminder_save_failed_snackbar'),
          content: Text('儲存提醒設定失敗，請再試一次'),
        ),
      );
    }
  }

  /// 儲存提醒設定；持久化失敗時經 [FlutterError.reportError] 上報
  /// （library: `reminder_sync`）並回傳 false（**不上拋**給 `onChanged`
  /// 的 void 回呼，不讓 App 崩潰，使用者可再次嘗試）。
  Future<bool> _persistSettings(
    WidgetRef ref,
    ReminderSettings settings,
  ) async {
    try {
      await ref.read(reminderSettingsProvider.notifier).set(settings);
      return true;
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'reminder_sync',
          context: ErrorDescription('儲存提醒設定失敗（已上報並提示使用者）'),
        ),
      );
      return false;
    }
  }

  /// 以 Material 時間選擇器挑選每日提醒時間；取消不變更。
  ///
  /// 選擇器固定 24 小時制（與本頁及設定摘要的 `HH:mm` 顯示一致）：對話框
  /// 位於 Navigator overlay，故經 `builder` 於對話框內覆寫 MediaQuery。
  Future<void> _pickTime(
    BuildContext context,
    WidgetRef ref,
    ReminderSettings settings,
  ) async {
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: settings.hour, minute: settings.minute),
      helpText: '選擇每日提醒時間',
      builder: (BuildContext dialogContext, Widget? child) => MediaQuery(
        data: MediaQuery.of(dialogContext)
            .copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null || !context.mounted) {
      return;
    }
    await ref
        .read(reminderSettingsProvider.notifier)
        .set(settings.copyWith(hour: picked.hour, minute: picked.minute));
  }
}

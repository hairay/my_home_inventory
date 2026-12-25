import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';

/// 到期提醒規則設定頁（`/settings/reminders`，PRD v1.3 §3-8 Phase 2 部分）。
///
/// 開關與時間選擇皆**即時儲存**（`reminderSettingsProvider.set`：先更新
/// state 再持久化；持久化失敗的例外向上拋出，不靜默吞錯）。通知排程
/// 本身屬 P2-7：本頁只負責設定，變更會先行保存。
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
              onChanged: (bool value) async {
                // set 先等待偏好載入完成再更新 state 並持久化；持久化
                // 失敗的例外向上拋出，不靜默吞錯。
                await ref
                    .read(reminderSettingsProvider.notifier)
                    .set(settings.copyWith(enabled: value));
              },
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
            const ListTile(
              key: Key('reminder_note'),
              leading: Icon(Icons.info_outline),
              title: Text('說明'),
              subtitle: Text(
                '開啟後，每天會於設定的時間推送到期彙整'
                '（已過期、快到期、低庫存）。通知排程將於 P2-7 生效，'
                '設定會先行保存。',
              ),
            ),
          ],
        ),
      ),
    );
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

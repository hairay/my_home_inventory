import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';
import 'package:my_home_inventory/features/items/domain/due_card.dart';
import 'package:my_home_inventory/features/reminders/data/boot_rescheduler.dart';

import '../../../helpers/fake_item_repository.dart';
import '../../../helpers/fake_notification_service.dart';
import '../../../helpers/fixed_clock.dart';

/// `runBootReschedule` 的邏輯測試（注入假件：假 repository、假
/// NotificationService、FixedClock）：
///
/// * 啟用 → schedule
/// * 未啟用 → cancelAll
/// * DB（repository）開啟／查詢失敗 → 上報不崩潰（例外由
///   `bootReschedulerMain` 吸收；本函式重新拋出供組裝層接手）
///
/// 「組裝真實依賴」的 `bootReschedulerMain`（ProviderContainer、平台
/// 通道）無法在單元測試驗證，見回報的已知限制。
void main() {
  final DateTime now = DateTime.utc(2026, 1, 15, 8, 30);

  DueLotCandidate candidate(String lotId) {
    return DueLotCandidate(
      item: Item(
        id: 'item-1',
        nodeId: 'node-1',
        name: '物品$lotId',
        currency: 'TWD',
        remindDaysBefore: 3,
        updatedAt: 0,
      ),
      lot: ItemLot(
        id: lotId,
        itemId: 'item-1',
        quantity: 1,
        expiryDate: formatIsoDate(DateTime.utc(2026, 1, 14)),
        expiryNeedsConfirm: false,
        updatedAt: 0,
      ),
      expiryDate: DateTime.utc(2026, 1, 14),
    );
  }

  test('啟用 → 依注入件排程每日提醒', () async {
    final FakeItemRepository repository = FakeItemRepository(
      candidates: <DueLotCandidate>[candidate('expired-1')],
    );
    final FakeNotificationService notifications = FakeNotificationService();

    await runBootReschedule(
      clock: FixedClock(now),
      readSettings: () async =>
          const ReminderSettings(enabled: true, hour: 8, minute: 0),
      itemRepository: repository,
      notificationService: notifications,
    );

    expect(notifications.scheduleCalls, 1);
    expect(notifications.cancelAllCalls, 0);
    expect(notifications.scheduledSettings.single.hour, 8);
    expect(notifications.scheduledDigests.single.expiredCount, 1);
  });

  test('未啟用 → cancelAll 且不排程', () async {
    final FakeItemRepository repository = FakeItemRepository();
    final FakeNotificationService notifications = FakeNotificationService();

    await runBootReschedule(
      clock: FixedClock(now),
      readSettings: () async =>
          const ReminderSettings(enabled: false, hour: 8, minute: 0),
      itemRepository: repository,
      notificationService: notifications,
    );

    expect(notifications.cancelAllCalls, 1);
    expect(notifications.scheduleCalls, 0);
    expect(repository.dueLotCandidateQueries, 0);
  });

  test('DB 查詢失敗 → 例外向上拋出（由組裝層上報吸收）、不排程、不崩潰', () async {
    final FakeItemRepository repository = FakeItemRepository()
      ..candidatesError = StateError('測試用：DB 開啟／查詢失敗');
    final FakeNotificationService notifications = FakeNotificationService();
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    // runBootReschedule 直接呼叫（不經 bootReschedulerMain 的 catch）時
    // 例外會重新拋出——模擬組裝層接手前的行為。
    await expectLater(
      runBootReschedule(
        clock: FixedClock(now),
        readSettings: () async =>
            const ReminderSettings(enabled: true, hour: 8, minute: 0),
        itemRepository: repository,
        notificationService: notifications,
      ),
      throwsStateError,
    );

    expect(notifications.scheduleCalls, 0);
    expect(
      reported.where(
        (FlutterErrorDetails details) =>
            details.library == 'reminder_scheduler',
      ),
      hasLength(1),
    );
  });
}

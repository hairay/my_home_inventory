import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';
import 'package:my_home_inventory/features/items/domain/due_card.dart';
import 'package:my_home_inventory/features/reminders/application/reminder_scheduler.dart';
import 'package:my_home_inventory/features/reminders/domain/digest_text.dart';

import '../../../helpers/fake_item_repository.dart';
import '../../../helpers/fake_notification_service.dart';
import '../../../helpers/fixed_clock.dart';

/// `ReminderScheduler.ensureReminderScheduled` 的流程測試（假
/// NotificationService、假 repository、FixedClock）：
///
/// * 啟用 → schedule 被呼叫且參數（settings、digest 內容）正確
/// * 未啟用 → cancelAll 且不排程
/// * 資料變動後重排 → 通知內容更新
/// * repository 拋錯 → 經 reportError 上報（library `reminder_scheduler`）
///   並重新拋出
///
/// 「今天」固定為 2026-01-15（UTC 日曆日；FixedClock 注入 UTC instant，
/// 與 `calendarDate` 的旗標保留語意一致）。
void main() {
  final DateTime now = DateTime.utc(2026, 1, 15, 8, 30);
  const ReminderSettings enabled = ReminderSettings(
    enabled: true,
    hour: 8,
    minute: 0,
  );

  DueLotCandidate candidate({
    required DateTime expiry,
    String lotId = 'lot-1',
    String itemId = 'item-1',
  }) {
    return DueLotCandidate(
      item: Item(
        id: itemId,
        nodeId: 'node-1',
        name: '物品$lotId',
        currency: 'TWD',
        remindDaysBefore: 3,
        updatedAt: 0,
      ),
      lot: ItemLot(
        id: lotId,
        itemId: itemId,
        quantity: 1,
        expiryDate: formatIsoDate(expiry),
        expiryNeedsConfirm: false,
        updatedAt: 0,
      ),
      expiryDate: expiry,
    );
  }

  LowStockItem lowStock(String itemId) {
    return LowStockItem(
      item: Item(
        id: itemId,
        nodeId: 'node-1',
        name: '低庫存',
        currency: 'TWD',
        minQuantity: 1,
        updatedAt: 0,
      ),
      totalQuantity: 0,
      minQuantity: 1,
    );
  }

  ReminderScheduler buildScheduler(
    FakeItemRepository repository,
    FakeNotificationService notifications, {
    ReminderSettings settings = enabled,
  }) {
    return ReminderScheduler(
      clock: FixedClock(now),
      itemRepository: repository,
      readSettings: () async => settings,
      notificationService: notifications,
    );
  }

  test('啟用 → schedule 被呼叫且帶入設定與當下彙整內容', () async {
    final FakeItemRepository repository = FakeItemRepository(
      candidates: <DueLotCandidate>[
        candidate(expiry: DateTime.utc(2026, 1, 14), lotId: 'expired-1'),
        candidate(expiry: DateTime.utc(2026, 1, 16), lotId: 'soon-1'),
      ],
      lowStock: <LowStockItem>[lowStock('low-1')],
    );
    final FakeNotificationService notifications = FakeNotificationService();

    await buildScheduler(repository, notifications).ensureReminderScheduled();

    expect(notifications.scheduleCalls, 1);
    expect(notifications.cancelAllCalls, 0);
    expect(notifications.scheduledSettings.single, enabled);
    final digest = notifications.scheduledDigests.single;
    expect(digest.expiredCount, 1);
    expect(digest.expiringCount, 1);
    expect(digest.lowStockCount, 1);
    // 通知內容即排程時的彙整摘要。
    expect(digestBody(digest), '已過期 1 筆 · 快到期 1 筆 · 低庫存 1 項');
  });

  test('未啟用 → cancelAll 且不排程', () async {
    final FakeItemRepository repository = FakeItemRepository(
      candidates: <DueLotCandidate>[
        candidate(expiry: DateTime.utc(2026, 1, 14), lotId: 'expired-1'),
      ],
      lowStock: <LowStockItem>[lowStock('low-1')],
    );
    final FakeNotificationService notifications = FakeNotificationService();

    await buildScheduler(
      repository,
      notifications,
      settings: const ReminderSettings(enabled: false, hour: 8, minute: 0),
    ).ensureReminderScheduled();

    expect(notifications.cancelAllCalls, 1);
    expect(notifications.scheduleCalls, 0);
    // 未啟用時不查詢待辦資料。
    expect(repository.dueLotCandidateQueries, 0);
    expect(repository.lowStockQueries, 0);
  });

  test('資料變動後重排 → 通知內容更新（排程前先 cancelAll 舊排程）', () async {
    final FakeItemRepository repository = FakeItemRepository(
      candidates: <DueLotCandidate>[
        candidate(expiry: DateTime.utc(2026, 1, 14), lotId: 'expired-1'),
        candidate(expiry: DateTime.utc(2026, 1, 16), lotId: 'soon-1'),
      ],
      lowStock: <LowStockItem>[],
    );
    final FakeNotificationService notifications = FakeNotificationService();
    final ReminderScheduler scheduler = buildScheduler(
      repository,
      notifications,
    );

    await scheduler.ensureReminderScheduled();
    expect(notifications.scheduledDigests.single.expiredCount, 1);
    expect(notifications.scheduledDigests.single.expiringCount, 1);
    expect(notifications.scheduledDigests.single.lowStockCount, 0);

    // 資料變動：用掉一個過期批次、補貨脫離低庫存→新增低庫存物品。
    repository.candidates = <DueLotCandidate>[
      candidate(expiry: DateTime.utc(2026, 1, 16), lotId: 'soon-1'),
    ];
    repository.lowStock = <LowStockItem>[lowStock('low-2')];
    await scheduler.ensureReminderScheduled();

    expect(notifications.scheduleCalls, 2);
    final digest = notifications.scheduledDigests.last;
    expect(digest.expiredCount, 0);
    expect(digest.expiringCount, 1);
    expect(digest.lowStockCount, 1);
    expect(digestBody(digest), '已過期 0 筆 · 快到期 1 筆 · 低庫存 1 項');
  });

  test(
    '到期候選查詢拋錯 → 經 reportError 上報（library reminder_scheduler）並重新拋出',
    () async {
      final FakeItemRepository repository = FakeItemRepository()
        ..candidatesError = StateError('測試用：到期候選查詢失敗');
      final FakeNotificationService notifications = FakeNotificationService();
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);

      await expectLater(
        buildScheduler(repository, notifications).ensureReminderScheduled(),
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
    },
  );

  test('低庫存查詢拋錯 → 同樣上報並重新拋出，且不排程', () async {
    final FakeItemRepository repository = FakeItemRepository()
      ..lowStockError = StateError('測試用：低庫存查詢失敗');
    final FakeNotificationService notifications = FakeNotificationService();
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    await expectLater(
      buildScheduler(repository, notifications).ensureReminderScheduled(),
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

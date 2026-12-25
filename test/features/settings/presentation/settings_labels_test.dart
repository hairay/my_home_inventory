import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/features/settings/application/maintenance_provider.dart';
import 'package:my_home_inventory/features/settings/presentation/settings_labels.dart';
import 'package:my_home_inventory/features/trash/domain/trash_repository.dart';

PurgeResult _purge({int items = 0, int nodes = 0}) => PurgeResult(
  cutoff: 0,
  purgedNodes: nodes,
  purgedItems: items,
  purgedLots: 0,
  purgedMedia: 0,
  purgedItemTags: 0,
  purgedIdentifiers: 0,
  removedFtsRows: 0,
  relativePaths: const <String>[],
);

MaintenanceSummary _summary({
  required MaintenanceTrigger trigger,
  int items = 2,
  int nodes = 1,
  List<String> deletedFiles = const <String>['a.jpg', 'b.jpg', 'c.jpg'],
  Map<String, String> failed = const <String, String>{},
}) => MaintenanceSummary(
  trigger: trigger,
  ranAt: DateTime.utc(2026, 1, 15, 8, 30),
  purge: _purge(items: items, nodes: nodes),
  deletedFiles: deletedFiles,
  keptReferenced: const <String>[],
  missingFiles: const <String>[],
  failed: failed,
);

void main() {
  group('reminderSummaryLabel', () {
    test('開啟 → 附每日 HH:mm；關閉 → 已關閉', () {
      expect(
        reminderSummaryLabel(const ReminderSettings(enabled: true, hour: 8)),
        '開啟 · 每日 08:00',
      );
      expect(
        reminderSummaryLabel(
          const ReminderSettings(enabled: true, hour: 21, minute: 5),
        ),
        '開啟 · 每日 21:05',
      );
      expect(
        reminderSummaryLabel(const ReminderSettings(enabled: false)),
        '已關閉',
      );
    });
  });

  group('fieldVisibilitySummaryLabel', () {
    test('全部顯示 → 全部欄位皆顯示；關閉 N 個 → 已關閉 N 個欄位', () {
      expect(fieldVisibilitySummaryLabel(const FieldVisibility()), '全部欄位皆顯示');
      expect(
        fieldVisibilitySummaryLabel(
          const FieldVisibility(warrantyDate: false, notes: false),
        ),
        '已關閉 2 個欄位',
      );
      expect(
        fieldVisibilitySummaryLabel(
          const FieldVisibility(
            warrantyDate: false,
            price: false,
            purchaseDate: false,
            url: false,
            loanedTo: false,
            notes: false,
            barcode: false,
            minQuantity: false,
            remindDaysBefore: false,
          ),
        ),
        '已關閉 9 個欄位',
      );
    });
  });

  group('tagCountLabel / batchCountLabel', () {
    test('標籤數與批次數；0 個批次 → 最近刪除是空的', () {
      expect(tagCountLabel(3), '3 個標籤');
      expect(tagCountLabel(0), '0 個標籤');
      expect(batchCountLabel(2), '2 個批次');
      expect(batchCountLabel(0), '最近刪除是空的');
    });
  });

  group('maintenanceSummaryLabel / maintenanceResultLabel', () {
    test('自動與手動來源、本地時間（UTC 08:30 於測試時區呈現）與數量', () {
      final MaintenanceSummary startup = _summary(
        trigger: MaintenanceTrigger.startup,
      );
      expect(maintenanceSummaryLabel(startup), startsWith('最近一次（自動）：'));
      expect(
        maintenanceSummaryLabel(startup),
        endsWith(' · 清除 2 件物品、1 個容器、3 個檔案'),
      );
      expect(
        maintenanceSummaryLabel(_summary(trigger: MaintenanceTrigger.manual)),
        startsWith('最近一次（手動）：'),
      );
    });

    test('有檔案清理失敗時附失敗數（摘要與 SnackBar 皆不靜默）', () {
      final MaintenanceSummary summary = _summary(
        trigger: MaintenanceTrigger.manual,
        failed: const <String, String>{
          'x.jpg': 'rejected: escapes base directory',
        },
      );
      expect(maintenanceSummaryLabel(summary), endsWith('3 個檔案（1 個檔案清理失敗）'));
      expect(
        maintenanceResultLabel(summary),
        '已清除 2 件物品、1 個容器、3 個檔案；1 個檔案清理失敗',
      );
    });

    test('無失敗時的 SnackBar 文案', () {
      expect(
        maintenanceResultLabel(_summary(trigger: MaintenanceTrigger.manual)),
        '已清除 2 件物品、1 個容器、3 個檔案',
      );
    });
  });

  test('ReminderSettings.timeLabel 為 24 小時制補零', () {
    expect(const ReminderSettings(hour: 8, minute: 0).timeLabel, '08:00');
    expect(const ReminderSettings(hour: 23, minute: 7).timeLabel, '23:07');
  });
}

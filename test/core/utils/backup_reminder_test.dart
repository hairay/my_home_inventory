import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/utils/backup_reminder.dart';

void main() {
  final now = DateTime.utc(2026, 12, 26, 8, 0);

  test('never backed up is overdue with actionable message', () {
    expect(isBackupOverdue(lastBackupAt: null, now: now), isTrue);
    expect(backupReminderLabel(lastBackupAt: null, now: now), contains('尚未建立'));
  });

  test('29 days ago is not overdue; 30 days ago is overdue', () {
    final day29 = now.subtract(const Duration(days: 29));
    final day30 = now.subtract(const Duration(days: 30));

    expect(isBackupOverdue(lastBackupAt: day29, now: now), isFalse);
    expect(backupReminderLabel(lastBackupAt: day29, now: now), '上次備份：29 天前');

    expect(isBackupOverdue(lastBackupAt: day30, now: now), isTrue);
    expect(
      backupReminderLabel(lastBackupAt: day30, now: now),
      contains('30 天'),
    );
  });
}

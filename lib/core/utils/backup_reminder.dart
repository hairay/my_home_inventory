/// Default backup reminder threshold in days (PRD v1.3 US-10).
const int kBackupReminderThresholdDays = 30;

/// Returns `true` when the user has never backed up or when [now] is at least
/// [thresholdDays] after [lastBackupAt].
bool isBackupOverdue({
  required DateTime? lastBackupAt,
  required DateTime now,
  int thresholdDays = kBackupReminderThresholdDays,
}) {
  if (lastBackupAt == null) {
    return true;
  }
  return now.toUtc().difference(lastBackupAt.toUtc()).inDays >= thresholdDays;
}

/// Human-readable backup status text for settings and reminder banners.
String backupReminderLabel({
  required DateTime? lastBackupAt,
  required DateTime now,
  int thresholdDays = kBackupReminderThresholdDays,
}) {
  if (lastBackupAt == null) {
    return '尚未建立任何備份，建議定期匯出以防資料遺失';
  }
  final daysAgo = now.toUtc().difference(lastBackupAt.toUtc()).inDays;
  if (daysAgo >= thresholdDays) {
    return '距離上次備份已 $daysAgo 天，建議立即備份';
  }
  return '上次備份：$daysAgo 天前';
}

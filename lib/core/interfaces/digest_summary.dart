/// 首頁今日待辦／每日彙整通知用的彙整摘要（PRD v1.3 §3.1：過期／快到期／
/// 低庫存三類行動卡片）。
class DigestSummary {
  const DigestSummary({
    required this.expiredCount,
    required this.expiringCount,
    required this.lowStockCount,
  });

  /// 已過期的批次數。
  final int expiredCount;

  /// 期限內即將到期的批次數。
  final int expiringCount;

  /// 低於低庫存門檻的物品數。
  final int lowStockCount;

  @override
  bool operator ==(Object other) {
    return other is DigestSummary &&
        other.expiredCount == expiredCount &&
        other.expiringCount == expiringCount &&
        other.lowStockCount == lowStockCount;
  }

  @override
  int get hashCode => Object.hash(expiredCount, expiringCount, lowStockCount);

  @override
  String toString() =>
      'DigestSummary(expired: $expiredCount, expiring: $expiringCount, '
      'lowStock: $lowStockCount)';
}

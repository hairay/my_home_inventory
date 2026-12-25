import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/features/items/domain/expiry_status.dart';

/// 依 [ExpiryStatus] 顯示文字與顏色的效期徽章（PRD §3.3）：
///
/// * expired →「已過期」（error 紅）
/// * expiringSoon →「今天到期」或「N 天後到期」（警示橙）
/// * fresh →「有效」（綠）
/// * none → 不顯示（[SizedBox.shrink]）
final class ExpiryBadge extends StatelessWidget {
  const ExpiryBadge({
    super.key,
    required this.status,
    required this.now,
    this.expiryDate,
  });

  /// 效期狀態（由 `expiryStatus` 以物品自訂門檻或預設門檻計算）。
  final ExpiryStatus status;

  /// 到期日（`status == expiringSoon` 時用來計算「N 天後到期」）。
  final DateTime? expiryDate;

  /// 「今天」（注入以便測試與邏輯一致）。
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final DateTime? expiry = expiryDate;
    final (String text, Color color)? detail = switch (status) {
      ExpiryStatus.none => null,
      // 防禦（nit）：expiringSoon 卻沒有日期屬資料不一致，不顯示以免
      // 誤導（正常計算路徑下 none 才會無日期）。
      ExpiryStatus.expiringSoon when expiry == null => null,
      ExpiryStatus.expired => ('已過期', Theme.of(context).colorScheme.error),
      ExpiryStatus.expiringSoon => (
        // m1：到期當天顯示「今天到期」而非「0 天後到期」。
        switch (daysUntil(expiry!, now)) {
          0 => '今天到期',
          final int days => '$days 天後到期',
        },
        const Color(0xFFEF6C00), // Material orange 800：警示但不刺眼。
      ),
      ExpiryStatus.fresh => ('有效', const Color(0xFF2E7D32)), // Green 800。
    };
    if (detail == null) {
      return const SizedBox.shrink();
    }
    final (String text, Color color) = detail;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        key: const Key('expiry_badge_text'),
        maxLines: 1,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}

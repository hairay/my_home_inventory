class InvalidMoveException implements Exception {
  final String message;
  const InvalidMoveException(this.message);

  @override
  String toString() => 'InvalidMoveException: $message';
}

class BackupVerificationException implements Exception {
  final String message;
  const BackupVerificationException(this.message);

  @override
  String toString() => 'BackupVerificationException: $message';
}

class EntityNotFoundException implements Exception {
  final String entityType;
  final String id;
  const EntityNotFoundException(this.entityType, this.id);

  @override
  String toString() => 'EntityNotFoundException: $entityType($id) not found';
}

/// 數量不合法（≤ 0、扣減後為負等）時拋出，且資料庫狀態必須保持不變
/// （AI_CODING_RULES.md §2.4：所有錯誤轉為明確的領域異常）。
class InvalidQuantityException implements Exception {
  final String message;
  const InvalidQuantityException(this.message);

  @override
  String toString() => 'InvalidQuantityException: $message';
}

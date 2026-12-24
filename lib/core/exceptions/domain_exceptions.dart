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

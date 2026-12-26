/// Field-level Last-Write-Wins sync merge engine & idempotent delta processor
/// (PRD v1.3 §6.4 / DATABASE_DESIGN.md §5).
///
/// * Does **not** rely on device clocks: compares server-assigned integer
///   versions inside `field_versions_json`.
/// * Tracks processed `op_id` values so re-sending an operation never
///   double-applies a `LOT_QTY_DELTA` (TC-SYNC-02).
/// * Clamps `LOT_QTY_DELTA` results at `0` so concurrent consumptions never
///   produce negative quantities.
final class SyncMergeResult {
  const SyncMergeResult({required this.fields, required this.fieldVersions});

  final Map<String, Object?> fields;
  final Map<String, int> fieldVersions;
}

/// Merges two versions of an entity's fields using server-assigned
/// `field_versions_json` (TC-SYNC-01).
SyncMergeResult mergeFieldVersions({
  required Map<String, Object?> localFields,
  required Map<String, int> localVersions,
  required Map<String, Object?> remoteFields,
  required Map<String, int> remoteVersions,
}) {
  final mergedFields = Map<String, Object?>.from(localFields);
  final mergedVersions = Map<String, int>.from(localVersions);

  final allKeys = <String>{
    ...localFields.keys,
    ...remoteFields.keys,
    ...localVersions.keys,
    ...remoteVersions.keys,
  };

  for (final key in allKeys) {
    final localVer = localVersions[key] ?? -1;
    final remoteVer = remoteVersions[key] ?? -1;
    if (remoteVer > localVer) {
      mergedFields[key] = remoteFields[key];
      mergedVersions[key] = remoteVer;
    } else if (remoteVer == localVer &&
        !mergedFields.containsKey(key) &&
        remoteFields.containsKey(key)) {
      mergedFields[key] = remoteFields[key];
      mergedVersions[key] = remoteVer;
    }
  }

  return SyncMergeResult(fields: mergedFields, fieldVersions: mergedVersions);
}

/// In-memory / testable processor for idempotent `LOT_QTY_DELTA` operations
/// enforcing the `>= 0` quantity floor (TC-SYNC-02).
final class LotDeltaProcessor {
  LotDeltaProcessor({Set<String>? processedOpIds})
    : _processedOpIds = processedOpIds ?? <String>{};

  final Set<String> _processedOpIds;

  /// Applies [delta] to [currentQuantity] for [opId].
  ///
  /// * Returns [currentQuantity] unchanged if [opId] was already processed.
  /// * Clamps the new quantity at `0` when the delta would push it negative.
  double applyDelta({
    required String opId,
    required double currentQuantity,
    required double delta,
  }) {
    final trimmedOpId = opId.trim();
    if (trimmedOpId.isEmpty) {
      throw ArgumentError.value(opId, 'opId', 'op_id 不得為空白');
    }
    if (!currentQuantity.isFinite || currentQuantity < 0) {
      throw ArgumentError.value(currentQuantity, 'currentQuantity', '現有數量無效');
    }
    if (!delta.isFinite) {
      throw ArgumentError.value(delta, 'delta', '數量差值必須為有限數');
    }
    if (!_processedOpIds.add(trimmedOpId)) {
      // Idempotent retry: already applied.
      return currentQuantity;
    }
    final next = currentQuantity + delta;
    return next < 0 ? 0 : next;
  }

  bool hasProcessed(String opId) => _processedOpIds.contains(opId.trim());
}

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/utils/clock.dart';

/// Result of merging a duplicate item into a primary item.
final class ItemMergeResult {
  const ItemMergeResult({
    required this.keptItemId,
    required this.mergedItemId,
    required this.movedLotCount,
    required this.movedMediaCount,
    required this.deleteBatchId,
  });

  final String keptItemId;
  final String mergedItemId;
  final int movedLotCount;
  final int movedMediaCount;
  final String deleteBatchId;
}

/// Merges two active items in a single transaction, moving lots, media, and
/// tags into [keepItemId], soft-deleting [mergeItemId], writing a `MERGE`
/// audit log, and refreshing `items_fts`.
Future<ItemMergeResult> mergeDuplicateItems(
  AppDatabase db, {
  required String keepItemId,
  required String mergeItemId,
  Clock clock = const SystemClock(),
}) {
  if (keepItemId == mergeItemId) {
    throw ArgumentError('不可將物品與自己合併');
  }
  const uuid = Uuid();
  return db.transaction(() async {
    final keep = await (db.select(
      db.items,
    )..where((t) => t.id.equals(keepItemId))).getSingleOrNull();
    if (keep == null || keep.deletedAt != null) {
      throw EntityNotFoundException('Item', keepItemId);
    }
    final merge = await (db.select(
      db.items,
    )..where((t) => t.id.equals(mergeItemId))).getSingleOrNull();
    if (merge == null || merge.deletedAt != null) {
      throw EntityNotFoundException('Item', mergeItemId);
    }

    final now = clock.now().millisecondsSinceEpoch;
    final batchId = uuid.v4();

    // 1) Move active lots and media onto keepItemId.
    final movedLots =
        await (db.update(db.itemLots)..where(
              (t) => t.itemId.equals(mergeItemId) & t.deletedAt.isNull(),
            ))
            .write(
              ItemLotsCompanion(
                itemId: Value(keepItemId),
                updatedAt: Value(now),
              ),
            );

    final movedMedia =
        await (db.update(db.media)..where(
              (t) => t.itemId.equals(mergeItemId) & t.deletedAt.isNull(),
            ))
            .write(
              MediaCompanion(itemId: Value(keepItemId), updatedAt: Value(now)),
            );

    // 2) Copy active tags that keepItemId does not already have.
    final mergeLinks = await (db.select(
      db.itemTags,
    )..where((t) => t.itemId.equals(mergeItemId) & t.deletedAt.isNull())).get();
    for (final link in mergeLinks) {
      final existing =
          await (db.select(db.itemTags)..where(
                (t) => t.itemId.equals(keepItemId) & t.tagId.equals(link.tagId),
              ))
              .getSingleOrNull();
      if (existing == null) {
        await db
            .into(db.itemTags)
            .insert(
              ItemTagsCompanion.insert(
                itemId: keepItemId,
                tagId: link.tagId,
                updatedAt: now,
              ),
            );
      } else if (existing.deletedAt != null) {
        await (db.update(db.itemTags)..where(
              (t) => t.itemId.equals(keepItemId) & t.tagId.equals(link.tagId),
            ))
            .write(
              ItemTagsCompanion(
                deletedAt: const Value(null),
                updatedAt: Value(now),
              ),
            );
      }
    }

    // 3) Soft-delete merged item (trigger removes its FTS row) and its
    //    polymorphic identifiers.
    await db.customUpdate(
      'UPDATE items SET deleted_at = ?, delete_batch_id = ?, updated_at = ? '
      'WHERE id = ? AND deleted_at IS NULL',
      variables: [
        Variable.withInt(now),
        Variable.withString(batchId),
        Variable.withInt(now),
        Variable.withString(mergeItemId),
      ],
      updates: {db.items, db.itemsFts},
    );
    await db.customUpdate(
      "UPDATE identifiers SET deleted_at = ?, updated_at = ? "
      "WHERE target_type = 'ITEM' AND target_id = ? AND deleted_at IS NULL",
      variables: [
        Variable.withInt(now),
        Variable.withInt(now),
        Variable.withString(mergeItemId),
      ],
      updates: {db.identifiers},
    );

    // 4) Record MERGE audit log and sync FTS on kept item.
    await db
        .into(db.inventoryLogs)
        .insert(
          InventoryLogsCompanion.insert(
            id: uuid.v4(),
            itemId: keepItemId,
            actionType: InventoryActionType.merge.storageValue,
            createdAt: now,
            note: Value('merged:$mergeItemId'),
          ),
        );
    await syncItemFts(db, keepItemId);

    return ItemMergeResult(
      keptItemId: keepItemId,
      mergedItemId: mergeItemId,
      movedLotCount: movedLots,
      movedMediaCount: movedMedia,
      deleteBatchId: batchId,
    );
  });
}

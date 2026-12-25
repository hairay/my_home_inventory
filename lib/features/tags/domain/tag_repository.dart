import 'package:my_home_inventory/core/database/app_database.dart';

/// Repository contract for tags and item↔tag links（PRD §3.6 標籤）.
///
/// Per the Phase 1 design decision the interface returns the Drift data
/// class [Tag] directly.
///
/// Every mutation runs in a single transaction and immediately refreshes the
/// FTS `tag_names` of every affected item (via `syncItemFts`), so searching
/// by tag name reflects attach/detach/rename/delete right away. `item_tags`
/// links are soft-deleted in place (row kept, `deleted_at` stamped) so
/// re-attaching the same tag revives the same row.
abstract class TagRepository {
  /// Returns the **active** tag whose trimmed name equals [name]'s trimmed
  /// value, creating it when none exists (名稱 trim；同名作用中標籤直接
  /// 回傳，不重複建立). Blank names are rejected ([ArgumentError]).
  Future<Tag> findOrCreateTag(String name, {String? colorHex});

  /// Live query of every active tag, ordered by `name, id`.
  Stream<List<Tag>> watchActiveTags();

  /// Live query of the active tags attached to the active item [itemId],
  /// ordered by `name, id`.
  Stream<List<Tag>> watchTagsOfItem(String itemId);

  /// Renames [tagId] to [name] (trim 後不得空白) and refreshes the FTS
  /// `tag_names` of every item carrying the tag, in one transaction.
  /// Renaming to a name that another active tag already uses is rejected
  /// ([ArgumentError]) — the partial unique index is the last line of
  /// defence.
  Future<void> renameTag(String tagId, String name);

  /// Soft-deletes [tagId] (`deleted_at` stamped; `item_tags` rows are
  /// **kept**) and refreshes the FTS `tag_names` of every item that carried
  /// the tag, so the deleted name immediately disappears from search — all
  /// in one transaction.
  Future<void> deleteTag(String tagId);

  /// Attaches [tagId] to [itemId] (a previously soft-deleted link is
  /// revived) and refreshes the item's FTS row in the same transaction.
  /// Attaching an already-attached active pair is a no-op. Missing or
  /// soft-deleted item/tag → [EntityNotFoundException].
  Future<void> attachTag(String itemId, String tagId);

  /// Detaches [tagId] from [itemId] (`item_tags.deleted_at` stamped) and
  /// refreshes the item's FTS row in the same transaction. Detaching a pair
  /// that is not actively linked, or operating on a missing/soft-deleted
  /// item or tag → [EntityNotFoundException].
  Future<void> detachTag(String itemId, String tagId);
}

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/utils/clock.dart';

import '../domain/tag_repository.dart';

/// Drift-backed [TagRepository].
///
/// Every mutation runs in a single transaction; the FTS refresh of affected
/// items happens **inside** the same transaction, so tag search stays
/// consistent with the link table at every commit boundary.
class DriftTagRepository implements TagRepository {
  DriftTagRepository(this._db, {Clock? clock})
    : _clock = clock ?? const SystemClock();

  final AppDatabase _db;
  final Clock _clock;
  static const Uuid _uuid = Uuid();

  @override
  Future<Tag> findOrCreateTag(String name, {String? colorHex}) async {
    final trimmed = _requireTrimmedName(name);
    final Tag? existing = await _activeTagByName(trimmed);
    if (existing != null) {
      return existing;
    }
    return _db.transaction(() async {
      // 交易內再查一次，避免並發建立同名標籤（partial unique index 為
      // 最後防線）。
      final Tag? raced = await _activeTagByName(trimmed);
      if (raced != null) {
        return raced;
      }
      final tagId = _uuid.v4();
      await _db
          .into(_db.tags)
          .insert(
            TagsCompanion.insert(
              id: tagId,
              name: trimmed,
              colorHex: Value(colorHex),
              updatedAt: _clock.now().millisecondsSinceEpoch,
            ),
          );
      return _requireTagRow(tagId);
    });
  }

  @override
  Stream<List<Tag>> watchActiveTags() {
    return (_db.select(_db.tags)
          ..where((tbl) => tbl.deletedAt.isNull())
          ..orderBy([
            (tbl) => OrderingTerm.asc(tbl.name),
            (tbl) => OrderingTerm.asc(tbl.id),
          ]))
        .watch();
  }

  @override
  Stream<List<Tag>> watchTagsOfItem(String itemId) {
    final query =
        _db.select(_db.tags).join([
            innerJoin(_db.itemTags, _db.itemTags.tagId.equalsExp(_db.tags.id)),
          ])
          ..where(_db.itemTags.itemId.equals(itemId))
          ..where(_db.itemTags.deletedAt.isNull())
          ..where(_db.tags.deletedAt.isNull())
          ..orderBy(<OrderingTerm>[
            OrderingTerm.asc(_db.tags.name),
            OrderingTerm.asc(_db.tags.id),
          ]);
    return query.watch().map(
      (List<TypedResult> rows) =>
          rows.map((TypedResult row) => row.readTable(_db.tags)).toList(),
    );
  }

  @override
  Future<void> renameTag(String tagId, String name) async {
    final trimmed = _requireTrimmedName(name);
    await _db.transaction(() async {
      final Tag tag = await _requireActiveTagRow(tagId);
      if (tag.name == trimmed) {
        return;
      }
      final Tag? duplicate = await _activeTagByName(trimmed);
      if (duplicate != null) {
        throw ArgumentError.value(name, 'name', '同名標籤已存在');
      }
      await (_db.update(_db.tags)..where((tbl) => tbl.id.equals(tagId))).write(
        TagsCompanion(
          name: Value(trimmed),
          updatedAt: Value(_clock.now().millisecondsSinceEpoch),
        ),
      );
      await _syncFtsOfTagItems(tagId);
    });
  }

  @override
  Future<void> deleteTag(String tagId) async {
    await _db.transaction(() async {
      await _requireActiveTagRow(tagId);
      await (_db.update(_db.tags)..where((tbl) => tbl.id.equals(tagId))).write(
        TagsCompanion(
          deletedAt: Value(_clock.now().millisecondsSinceEpoch),
          updatedAt: Value(_clock.now().millisecondsSinceEpoch),
        ),
      );
      // item_tags 列保留（軟刪除語意）；FTS 的 tag_names 立即排除此標籤
      // （_tagNamesFor 只取作用中標籤）。
      await _syncFtsOfTagItems(tagId);
    });
  }

  @override
  Future<void> attachTag(String itemId, String tagId) async {
    await _db.transaction(() async {
      await _requireActiveItemRow(itemId);
      await _requireActiveTagRow(tagId);
      final ItemTag? link = await _linkRow(itemId, tagId);
      if (link == null) {
        await _db
            .into(_db.itemTags)
            .insert(
              ItemTagsCompanion.insert(
                itemId: itemId,
                tagId: tagId,
                updatedAt: _clock.now().millisecondsSinceEpoch,
              ),
            );
      } else if (link.deletedAt != null) {
        // 復活先前軟刪除的連結（複合主鍵唯一，不能重複插入）。
        await (_db.update(_db.itemTags)..where(
              (tbl) => tbl.itemId.equals(itemId) & tbl.tagId.equals(tagId),
            ))
            .write(
              ItemTagsCompanion(
                deletedAt: const Value(null),
                updatedAt: Value(_clock.now().millisecondsSinceEpoch),
              ),
            );
      } else {
        // 已附加：no-op，不寫資料庫、不刷新 FTS。
        return;
      }
      await syncItemFts(_db, itemId);
    });
  }

  @override
  Future<void> detachTag(String itemId, String tagId) async {
    await _db.transaction(() async {
      await _requireActiveItemRow(itemId);
      await _requireActiveTagRow(tagId);
      await _requireActiveLinkRow(itemId, tagId);
      await (_db.update(_db.itemTags)..where(
            (tbl) => tbl.itemId.equals(itemId) & tbl.tagId.equals(tagId),
          ))
          .write(
            ItemTagsCompanion(
              deletedAt: Value(_clock.now().millisecondsSinceEpoch),
              updatedAt: Value(_clock.now().millisecondsSinceEpoch),
            ),
          );
      await syncItemFts(_db, itemId);
    });
  }

  // -- row helpers ----------------------------------------------------------

  Future<Tag?> _activeTagByName(String trimmedName) {
    return (_db.select(_db.tags)
          ..where((tbl) => tbl.name.equals(trimmedName))
          ..where((tbl) => tbl.deletedAt.isNull()))
        .getSingleOrNull();
  }

  Future<Tag?> _getTagRow(String id) {
    return (_db.select(
      _db.tags,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
  }

  Future<Item?> _getItemRow(String id) {
    return (_db.select(
      _db.items,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
  }

  Future<ItemTag?> _linkRow(String itemId, String tagId) {
    return (_db.select(_db.itemTags)
          ..where((tbl) => tbl.itemId.equals(itemId))
          ..where((tbl) => tbl.tagId.equals(tagId)))
        .getSingleOrNull();
  }

  Future<Tag> _requireTagRow(String id) async {
    final tag = await _getTagRow(id);
    if (tag == null) {
      throw EntityNotFoundException('Tag', id);
    }
    return tag;
  }

  Future<Tag> _requireActiveTagRow(String id) async {
    final tag = await _getTagRow(id);
    if (tag == null || tag.deletedAt != null) {
      throw EntityNotFoundException('Tag', id);
    }
    return tag;
  }

  Future<void> _requireActiveItemRow(String id) async {
    final item = await _getItemRow(id);
    if (item == null || item.deletedAt != null) {
      throw EntityNotFoundException('Item', id);
    }
  }

  Future<ItemTag> _requireActiveLinkRow(String itemId, String tagId) async {
    final link = await _linkRow(itemId, tagId);
    if (link == null || link.deletedAt != null) {
      throw EntityNotFoundException('ItemTag', '$itemId/$tagId');
    }
    return link;
  }

  /// 於呼叫端交易內刷新所有帶 [tagId] 標籤之物品的 FTS 列
  /// （改名／刪除標籤後，`tag_names` 立即反映）。
  Future<void> _syncFtsOfTagItems(String tagId) async {
    final rows =
        await (_db.select(_db.itemTags)
              ..where((tbl) => tbl.tagId.equals(tagId))
              ..where((tbl) => tbl.deletedAt.isNull()))
            .get();
    await syncItemsFts(_db, rows.map((ItemTag row) => row.itemId));
  }

  String _requireTrimmedName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(name, 'name', '標籤名稱不得為空白');
    }
    return trimmed;
  }
}

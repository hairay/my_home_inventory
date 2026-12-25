import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/tags/domain/tag_repository.dart';

/// 轉發給 [inner] 的假 [TagRepository]：未指定 override 的方法直接交給
/// [inner]，指定的 override 取代之行為（供 widget 測試製造清單載入失敗）。
final class DelegatingTagRepository implements TagRepository {
  DelegatingTagRepository(this.inner, {this.watchActiveTagsOverride});

  final TagRepository inner;
  final Stream<List<Tag>> Function()? watchActiveTagsOverride;

  @override
  Future<Tag> findOrCreateTag(String name, {String? colorHex}) =>
      inner.findOrCreateTag(name, colorHex: colorHex);

  @override
  Stream<List<Tag>> watchActiveTags() {
    return watchActiveTagsOverride?.call() ?? inner.watchActiveTags();
  }

  @override
  Stream<List<Tag>> watchTagsOfItem(String itemId) =>
      inner.watchTagsOfItem(itemId);

  @override
  Future<void> renameTag(String tagId, String name) =>
      inner.renameTag(tagId, name);

  @override
  Future<void> deleteTag(String tagId) => inner.deleteTag(tagId);

  @override
  Future<void> attachTag(String itemId, String tagId) =>
      inner.attachTag(itemId, tagId);

  @override
  Future<void> detachTag(String itemId, String tagId) =>
      inner.detachTag(itemId, tagId);
}

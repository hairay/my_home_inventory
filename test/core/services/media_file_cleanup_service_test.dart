import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/services/media_file_cleanup_service.dart';

import '../../helpers/test_database.dart';

void main() {
  late Directory baseDir;
  late Directory outsideDir;
  const service = MediaFileCleanupService();

  setUp(() async {
    baseDir = await Directory.systemTemp.createTemp('media_cleanup_base');
    outsideDir = await Directory.systemTemp.createTemp('media_cleanup_outside');
  });

  tearDown(() async {
    await deleteTempDirectory(baseDir);
    await deleteTempDirectory(outsideDir);
  });

  Future<File> createFile(Directory dir, String relativePath) async {
    final file = File('${dir.path}${Platform.pathSeparator}$relativePath');
    await file.parent.create(recursive: true);
    await file.writeAsBytes([1, 2, 3]);
    return file;
  }

  test('無參照檔案被刪除；media／nodes 參照的保留；不存在 → missing；逃逸路徑 → rejected', () async {
    final db = createTestDatabase();
    final deletedFile = await createFile(baseDir, 'photos/deleted.jpg');
    final keptMediaFile = await createFile(baseDir, 'photos/kept.jpg');
    final keptThumbFile = await createFile(baseDir, 'thumbs/kept_s.jpg');
    final keptBackgroundFile = await createFile(baseDir, 'backgrounds/bg.jpg');
    final outsideFile = await createFile(outsideDir, 'outside.jpg');

    // media：作用中列參照 file_path 與 thumb_path。
    await db.customStatement(
      "INSERT INTO nodes (id, parent_id, name, node_type, template_type, "
      "material_path, background_image_path, updated_at) VALUES ('n1', NULL, "
      "'客廳', 'SPACE', 'CUSTOM', '/n1/', 'backgrounds/bg.jpg', 1)",
    );
    await db.customStatement(
      'INSERT INTO items (id, node_id, name, updated_at) '
      "VALUES ('i1', 'n1', '相簿', 1)",
    );
    await db.customStatement(
      'INSERT INTO media (id, item_id, file_path, thumb_path, media_type, '
      "created_at, updated_at) VALUES ('m1', 'i1', 'photos/kept.jpg', "
      "'thumbs/kept_s.jpg', 'IMAGE', 1, 1)",
    );
    // 已軟刪除的 media 列同樣視為參照（ purge 只刪列，檔案由此服務刪）。
    await db.customStatement(
      'INSERT INTO media (id, item_id, file_path, media_type, created_at, '
      "updated_at, deleted_at) VALUES ('m2', 'i1', "
      "'photos/soft-deleted-row.jpg', 'IMAGE', 1, 1, 5)",
    );
    await createFile(baseDir, 'photos/soft-deleted-row.jpg');
    // original_path（去背前原圖）的參照同樣保留檔案。
    await db.customStatement(
      'INSERT INTO media (id, item_id, file_path, original_path, media_type, '
      "created_at, updated_at) VALUES ('m3', 'i1', 'photos/other.jpg', "
      "'originals/kept.png', 'IMAGE', 1, 1)",
    );
    final keptOriginalFile = await createFile(baseDir, 'originals/kept.png');

    final result = await service.cleanup(db, baseDir, [
      'photos/deleted.jpg',
      'photos/kept.jpg',
      'thumbs/kept_s.jpg',
      'backgrounds/bg.jpg',
      'photos/soft-deleted-row.jpg',
      'originals/kept.png',
      'missing.jpg',
      '../outside.jpg',
      outsideFile.path,
    ]);

    // 刪除成功。
    expect(result.deleted, ['photos/deleted.jpg']);
    expect(deletedFile.existsSync(), isFalse);

    // 仍被參照的保留。
    expect(result.keptReferenced, [
      'photos/kept.jpg',
      'thumbs/kept_s.jpg',
      'backgrounds/bg.jpg',
      'photos/soft-deleted-row.jpg',
      'originals/kept.png',
    ]);
    expect(keptMediaFile.existsSync(), isTrue);
    expect(keptThumbFile.existsSync(), isTrue);
    expect(keptBackgroundFile.existsSync(), isTrue);
    expect(keptOriginalFile.existsSync(), isTrue);
    expect(
      File(
        '${baseDir.path}${Platform.pathSeparator}photos${Platform.pathSeparator}'
        'soft-deleted-row.jpg',
      ).existsSync(),
      isTrue,
    );

    // 檔案不存在。
    expect(result.missing, ['missing.jpg']);

    // `..` 逃逸與絕對路徑皆拒絕，baseDir 外檔案完好。
    expect(
      result.failed.keys,
      containsAll(['../outside.jpg', outsideFile.path]),
    );
    for (final value in result.failed.values) {
      expect(value, 'rejected: escapes base directory');
    }
    expect(outsideFile.existsSync(), isTrue);

    // 沒有任何靜默失敗：failed 只含 rejected 兩筆。
    expect(result.failed, hasLength(2));
  });

  test('`a/../../x.jpg` 形式的逃逸也被拒絕；`.` 與空字串不刪任何東西', () async {
    final db = createTestDatabase();
    final outsideFile = await createFile(outsideDir, 'outside.jpg');

    final result = await service.cleanup(db, baseDir, [
      'a/../../outside.jpg',
      '.',
      '',
    ]);

    expect(result.deleted, isEmpty);
    expect(result.keptReferenced, isEmpty);
    expect(result.missing, isEmpty);
    expect(result.failed.keys.toSet(), {'a/../../outside.jpg', '.', ''});
    expect(outsideFile.existsSync(), isTrue);
  });

  test('刪除失敗（檔案為唯讀）記入 failed 且不靜默', () async {
    // 以 Windows 唯讀屬性讓 DeleteFileW 失敗；其他平台無法以可攜方式
    // 製造刪除失敗，顯式跳過（服務本身仍有 try/catch 防護）。
    if (!Platform.isWindows) {
      markTestSkipped('僅於 Windows 驗證（以 attrib 製造刪除失敗）');
      return;
    }
    final db = createTestDatabase();
    final readonly = await createFile(baseDir, 'photos/readonly.jpg');
    final setReadonly = await Process.run('attrib', ['+R', readonly.path]);
    addTearDown(() => Process.run('attrib', ['-R', readonly.path]));
    expect(setReadonly.exitCode, 0);

    final result = await service.cleanup(db, baseDir, ['photos/readonly.jpg']);

    expect(result.deleted, isEmpty);
    expect(result.keptReferenced, isEmpty);
    expect(result.missing, isEmpty);
    expect(result.failed, contains('photos/readonly.jpg'));
    expect(
      result.failed['photos/readonly.jpg'],
      isNot('rejected: escapes base directory'),
    );
    expect(readonly.existsSync(), isTrue);
  });

  test('base 內的 junction 指向外部時，不刪除外部檔案且記為 rejected', () async {
    final db = createTestDatabase();
    final externalDir = await Directory.systemTemp.createTemp(
      'media_cleanup_external',
    );
    addTearDown(() => deleteTempDirectory(externalDir));
    final externalFile = await createFile(externalDir, 'target.txt');

    final junctionPath = '${baseDir.path}${Platform.pathSeparator}junction';
    final mklink = await Process.run('cmd', [
      '/c',
      'mklink',
      '/J',
      junctionPath,
      externalDir.path,
    ]);
    if (mklink.exitCode != 0) {
      markTestSkipped('mklink /J 不可用：${mklink.stderr}');
      return;
    }
    // teardown 先移除 junction 本身（不遞迴，不會刪到外部內容），
    // 再由外層 tearDown 刪除各暫存目錄。
    addTearDown(() async {
      final junction = Directory(junctionPath);
      if (junction.existsSync()) {
        await junction.delete();
      }
    });

    final result = await service.cleanup(db, baseDir, ['junction/target.txt']);

    expect(result.deleted, isEmpty);
    expect(result.keptReferenced, isEmpty);
    expect(result.missing, isEmpty);
    expect(
      result.failed['junction/target.txt'],
      'rejected: resolves outside base directory',
    );
    // junction 本身與外部檔案皆完好。
    expect(Directory(junctionPath).existsSync(), isTrue);
    expect(externalFile.existsSync(), isTrue);
  });
}

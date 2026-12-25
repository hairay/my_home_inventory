import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import 'package:my_home_inventory/core/database/app_database.dart';

/// Result of one media file cleanup run.
class FileCleanupResult {
  /// Relative paths whose file was deleted successfully.
  final List<String> deleted;

  /// Relative paths kept because a `media` row (file_path / thumb_path /
  /// original_path) or `nodes.background_image_path` still references them.
  final List<String> keptReferenced;

  /// Relative paths whose file does not exist on disk.
  final List<String> missing;

  /// Relative paths that were rejected or whose deletion failed, mapped to
  /// the reason (never silently swallowed).
  final Map<String, String> failed;

  const FileCleanupResult({
    required this.deleted,
    required this.keptReferenced,
    required this.missing,
    required this.failed,
  });
}

/// Deletes the physical files behind purged media rows
/// (DATABASE_DESIGN.md §4.3 step 3).
///
/// MUST be called **after** the purge transaction committed: the reference
/// check below only sees rows still present, and deleting files before the
/// commit could remove files of a run that later rolls back. Failures are
/// reported per path in [FileCleanupResult.failed]; the caller (or the
/// orphan-file scan) retries them later.
class MediaFileCleanupService {
  const MediaFileCleanupService();

  /// Removes files for [relativePaths] below [baseDir].
  ///
  /// Safety rules:
  /// * a path is only ever resolved *inside* [baseDir]; anything absolute or
  ///   escaping it (`..` components) is rejected and left untouched;
  /// * junctions/symlinks are resolved on both the base directory and the
  ///   target before deleting, and the **resolved** target must stay inside
  ///   the **resolved** base — a junction inside the base pointing elsewhere
  ///   is never followed (`rejected: resolves outside base directory`);
  /// * a target whose symbolic links cannot be resolved is recorded in
  ///   `failed` and left untouched;
  /// * a path still referenced by the database is kept;
  /// * only plain files are deleted; IO failures are recorded per path.
  Future<FileCleanupResult> cleanup(
    AppDatabase db,
    Directory baseDir,
    Iterable<String> relativePaths,
  ) async {
    final deleted = <String>[];
    final keptReferenced = <String>[];
    final missing = <String>[];
    final failed = <String, String>{};

    // 無任何待處理路徑（例如啟動時沒有過期資料）：直接回傳空結果，
    // 不解析基底目錄、不做任何檔案系統存取。
    if (relativePaths.isEmpty) {
      return FileCleanupResult(
        deleted: deleted,
        keptReferenced: keptReferenced,
        missing: missing,
        failed: failed,
      );
    }

    final base = Directory(p.normalize(p.absolute(baseDir.path)));
    final textualPrefix = base.path.endsWith(p.separator)
        ? base.path
        : '${base.path}${p.separator}';

    // Resolve the base once: the authoritative containment check below
    // compares against the real location, so a symlinked base cannot widen
    // the sandbox.
    String resolvedBasePath;
    try {
      resolvedBasePath = await base.resolveSymbolicLinks();
    } on FileSystemException {
      // Fall back to the textual path; the per-path resolution below still
      // guards every deletion.
      resolvedBasePath = base.path;
    }
    final resolvedPrefix = resolvedBasePath.endsWith(p.separator)
        ? resolvedBasePath
        : '$resolvedBasePath${p.separator}';

    for (final rawPath in relativePaths) {
      // 1) Path safety: reject absolute paths and `..` escapes before any
      //    filesystem or database access.
      final normalized = p.normalize(p.join(base.path, rawPath));
      if (p.isAbsolute(rawPath) || !normalized.startsWith(textualPrefix)) {
        failed[rawPath] = 'rejected: escapes base directory';
        continue;
      }

      // 2) Still referenced by media or node backgrounds → keep the file.
      final referenced = await _isReferenced(db, rawPath);
      if (referenced) {
        keptReferenced.add(rawPath);
        continue;
      }

      final file = File(normalized);
      if (!await file.exists()) {
        missing.add(rawPath);
        continue;
      }

      // 3) Symlink/junction resolution: never delete through a link that
      //    lands outside the (resolved) base directory.
      final String resolvedPath;
      try {
        resolvedPath = await file.resolveSymbolicLinks();
      } on FileSystemException {
        failed[rawPath] = 'rejected: cannot resolve symbolic links';
        continue;
      }
      if (!resolvedPath.startsWith(resolvedPrefix)) {
        failed[rawPath] = 'rejected: resolves outside base directory';
        continue;
      }

      try {
        await File(resolvedPath).delete();
        deleted.add(rawPath);
      } on FileSystemException catch (error) {
        failed[rawPath] =
            '${error.message} (errno ${error.osError?.errorCode})';
      }
    }

    return FileCleanupResult(
      deleted: deleted,
      keptReferenced: keptReferenced,
      missing: missing,
      failed: failed,
    );
  }

  /// True when any active-or-deleted `media` row (any of the three path
  /// columns) or any `nodes.background_image_path` still stores [path].
  Future<bool> _isReferenced(AppDatabase db, String path) async {
    final row = await db
        .customSelect(
          'SELECT EXISTS ('
          '  SELECT 1 FROM media '
          '  WHERE file_path = ? OR thumb_path = ? OR original_path = ?'
          ') OR EXISTS ('
          '  SELECT 1 FROM nodes WHERE background_image_path = ?'
          ') AS referenced',
          variables: [
            Variable.withString(path),
            Variable.withString(path),
            Variable.withString(path),
            Variable.withString(path),
          ],
          readsFrom: {db.media, db.nodes},
        )
        .getSingle();
    return row.read<int>('referenced') == 1;
  }
}

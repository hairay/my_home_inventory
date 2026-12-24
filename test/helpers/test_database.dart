import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';

/// Creates an in-memory [AppDatabase] that is closed automatically when the
/// test finishes.
AppDatabase createTestDatabase() {
  final db = AppDatabase(NativeDatabase.memory());
  addTearDown(db.close);
  return db;
}

/// Deletes a temporary [dir], retrying briefly because Windows can keep the
/// database file locked for a short moment after the connection is closed.
Future<void> deleteTempDirectory(Directory dir) async {
  for (var attempt = 1; attempt < 5; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
  await dir.delete(recursive: true);
}

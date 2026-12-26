import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';
import 'package:my_home_inventory/core/interfaces/notification_service.dart';
import 'package:my_home_inventory/core/interfaces/preferences_store.dart';
import 'package:my_home_inventory/core/services/backup_service.dart';
import 'package:my_home_inventory/core/services/encrypted_backup_service.dart';
import 'package:my_home_inventory/core/services/flutter_local_notification_service.dart';
import 'package:my_home_inventory/core/services/local_barcode_service.dart';
import 'package:my_home_inventory/core/services/local_ocr_service.dart';
import 'package:my_home_inventory/core/services/mlkit_recognition_service.dart';
import 'package:my_home_inventory/core/services/shared_preferences_store.dart';
import 'package:my_home_inventory/core/services/system_image_picker_service.dart';
import 'package:my_home_inventory/core/utils/clock.dart';

/// 注入式時間來源；正式環境為 [SystemClock]，測試可覆寫為固定時間。
final clockProvider = Provider<Clock>((ref) => const SystemClock());

/// 應用程式資料庫（SQLite）。
///
/// 以 [LazyDatabase] 延後開啟：首次查詢時才取得
/// `getApplicationDocumentsDirectory()` 並以
/// `NativeDatabase.createInBackground` 於背景 isolate 開啟
/// [kDatabaseFileName]。
final databaseProvider = Provider<AppDatabase>((ref) {
  final AppDatabase db = AppDatabase(
    LazyDatabase(() async {
      final Directory dir = await getApplicationDocumentsDirectory();
      return NativeDatabase.createInBackground(
        File(p.join(dir.path, kDatabaseFileName)),
      );
    }),
  );
  ref.onDispose(db.close);
  return db;
});

/// 使用者偏好儲存；正式環境以 shared_preferences 實作。
final preferencesStoreProvider = FutureProvider<PreferencesStore>((ref) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return SharedPreferencesStore(prefs);
});

/// 通知能力；P2-7 起為 `flutter_local_notifications` 的真實實作
/// （排程與權限集中於 `FlutterLocalNotificationService`，plugin 呼叫
/// 不外洩）。Widget 測試經 `pumpApp` 預設以假實作覆寫本 provider，
/// 不觸碰 platform channel。
final notificationServiceProvider = Provider<NotificationService>((ref) {
  return FlutterLocalNotificationService(clock: ref.watch(clockProvider));
});

/// 裝置端 OCR 能力介面（Android 預設注入 Google ML Kit 繁中辨識；
/// 其他平台與測試可透過 provider override 注入）。
final ocrServiceProvider = Provider<OcrService>((ref) {
  if (!kIsWeb && Platform.isAndroid) {
    return const LocalOcrService(textExtractor: extractTextWithMlKit);
  }
  return const LocalOcrService();
});

/// 裝置端條碼掃描能力介面（Android 預設注入 Google ML Kit；
/// 其他平台與測試可透過 provider override 注入）。
final barcodeServiceProvider = Provider<BarcodeService>((ref) {
  if (!kIsWeb && Platform.isAndroid) {
    return const LocalBarcodeService(scanner: scanBarcodesWithMlKit);
  }
  return const LocalBarcodeService();
});

/// 影像來源選擇介面（相機／相簿；測試可 override 假實作）。
final imagePickerServiceProvider = Provider<ImagePickerService>((ref) {
  return SystemImagePickerService();
});

/// 本機 ZIP 備份與驗證還原服務（PRD v1.3 §6.3）。
final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(clock: ref.watch(clockProvider));
});

/// 加密備份服務（Argon2id + AES-256-GCM AEAD，PRD v1.3 §6.3）。
final encryptedBackupServiceProvider = Provider<EncryptedBackupService>((ref) {
  return EncryptedBackupService(
    backupService: ref.watch(backupServiceProvider),
  );
});

// 各 Repository 的 provider 依功能放置於 `lib/features/<f>/data/`
// 的 *_repository_providers.dart，避免 core 反向依賴 features。

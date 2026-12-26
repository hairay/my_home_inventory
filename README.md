# my_home_inventory

居家物品與效期管理 App（離線優先；Android / iOS 為主，預留桌面擴充）。
目前處於 **Phase 1–4 核心與 Phase 5 桌面佈局／同步邏輯已完成** 的狀態（原生相機／ML Kit、雲端 OAuth 上傳與 Supabase 後端待實機／憑證接入）。

## 目前狀態：已完成範圍

* **Drift schema v1**：10 張核心表 + `items_fts`（FTS5 `trigram`）+ 軟刪除 trigger，
  以 `lib/core/database/schema_sql.dart` 經 SQLite 驗證的 DDL 建庫（未用 `m.createAll()`），
  `PRAGMA foreign_keys = ON` 等設定於 `beforeOpen` 套用。
* **FTS**：`lib/core/database/fts/` 提供 `syncItemFts`／`syncItemsFts`／`syncSubtreeFts`、
  `rebuildItemsFts()` 完整重建，以及 1–2 字走 `LIKE`、≥3 字走 trigram 的查詢路由器。
* **NodeRepository**（spaces）：空間／容器建立、搬移（防循環，DATABASE_DESIGN §4.1）、改名，
  並同步受影響物品的 FTS 位置麵包屑。
* **ItemRepository**（items）：品項建立／更新／搬移／查詢（軟刪除與還原由
  TrashRepository 負責）、條碼查詢（TC-BAR-03）、批次（item_lots）新增／扣減／調整
  （TC-LOT-01），全部寫入 `inventory_logs` 稽核紀錄。
* **TrashRepository**（trash）：子樹與單物品軟刪除、`delete_batch_id` 整批還原（TC-DB-03）、
  30 天過期硬清理 `purgeExpired()`（TC-BKP-02 的 DB 部分）。
* **SearchRepository**（search）：依查詢長度路由的 FTS／LIKE 搜尋（TC-FTS-01～03）。
* **純邏輯**：`DateOcrParser`（TC-OCR-01～08）、ISO 純日期轉換（`iso_date.dart`）、
  常數（`core/constants.dart`）、注入時鐘（`clock.dart`）。
* **媒體檔清理**：`MediaFileCleanupService` 在 purge 交易 commit 後刪除無引用實體檔，
  含路徑逃逸（`..`、絕對路徑）防護。

* **主要 UI 與通知（Phase 2）**：首頁待辦卡片（已過期／快到期／低庫存、左滑用完與右滑延後）、
  空間與容器總覽／內容頁（網格與條列、防循環搬移）、物品詳情與多批次編輯、
  搜尋與篩選面板、標籤管理、最近刪除批次還原、設定頁、每日彙整通知與 Android
  `BootReceiver` 開機重排。

* **相機建檔與條碼快取（Phase 3 核心）**：`LocalOcrService` / `LocalBarcodeService`（可注入原生引擎）、
  `DriftBarcodeCacheRepository` 與 `BarcodeLookupCoordinator`（`USER` 覆寫離線優先，TC-BAR-01）、
  `HttpBarcodeLookupService`（Open Food Facts / Open Library）、`/capture` 單拍建檔與人工確認頁。
* **備份、加密、匯出與合併（Phase 4 核心）**：`BackupService`（`VACUUM INTO` + `media/` + `manifest.json` SHA-256
  與暫存目錄 `PRAGMA integrity_check`，TC-BKP-01～03）、`EncryptedBackupService`（`Argon2id` + `AES-256-GCM`，
  TC-BKP-04）、`/settings/backup` 頁面、30 天未備份判定、`CsvInventoryService` 匯出匯入與 `mergeDuplicateItems`。
* **跨平台與同步核心（Phase 5 核心）**：桌面寬螢幕（`> 1024px`）`NavigationRail` 三欄佈局與 `Ctrl/Cmd+K`
  （TC-PLAT-01）、欄位級 LWW 合併與冪等 `LOT_QTY_DELTA` 引擎（TC-SYNC-01～02）。

尚待實機／外部服務接入：原生相機與 ML Kit / Apple Vision、Google Drive / iCloud 雲端上傳、
Supabase 家庭同步與 RLS（TC-AUTH-01）、PDF 報表／去背／NFC／BYOK AI 與 Sprint 0 實拍 OCR 基準測試。

## 目錄結構（feature-first Clean Architecture）

```
lib/
  main.dart                      # 佔位 App 殼
  core/
    constants.dart               # 全域常數（保留天數、搜尋上限、trigram 門檻）
    database/                    # Drift 表定義、schema_sql DDL、FTS 同步與路由
    exceptions/                  # 領域例外（EntityNotFound / InvalidMove / InvalidQuantity …）
    interfaces/                  # 平台能力抽象介面（Ocr/Barcode/BackgroundRemoval/Nfc）
    services/                    # MediaFileCleanupService
    utils/                       # Clock、DateOcrParser、ISO 日期
  features/
    spaces/    # NodeRepository（搬移、改名、建立）
    items/     # ItemRepository（品項、批次、條碼、稽核 log）
    trash/     # TrashRepository（軟刪除、整批還原、30 天 purge）
    search/    # SearchRepository（FTS／LIKE 路由）
    home|camera_capture|settings/   # Phase 2/3 佔位
test/
  core/        # schema、PRAGMA、FTS、enum、OCR parser、ISO 日期、媒體清理
  features/    # 各 Repository 的 in-memory DB 測試
  helpers/     # createTestDatabase、FixedClock、deleteTempDirectory
tools/
  test_db_and_ocr.py           # Sprint 0 歷史驗證腳本（以 Python 內建 SQLite 驗證 DDL／FTS／OCR 可行性）
```

## 本機開發與驗證閘門

Windows（PowerShell）需先將 Flutter 加入 PATH：

```powershell
$env:PATH = 'E:\dev\flutter\bin;' + $env:PATH
```

```bash
flutter pub get
dart format --set-exit-if-changed .
flutter analyze
flutter test --coverage
flutter build apk --debug
python tools/test_db_and_ocr.py   # Sprint 0 歷史驗證腳本
```

## 驗收測試案例對應（自動化部分）

| 測試 ID | 測試檔 |
| :--- | :--- |
| TC-DB-01（搬移子樹路徑＋FTS） | `test/features/spaces/drift_node_repository_test.dart` |
| TC-DB-02（防循環／InvalidMoveException） | `test/features/spaces/drift_node_repository_test.dart` |
| TC-DB-03（整批刪除＋還原） | `test/features/trash/drift_trash_repository_test.dart` |
| TC-FTS-01（改名後索引即時反映） | `test/features/search/drift_search_repository_test.dart` |
| TC-FTS-02（1–2 字走 LIKE） | `test/features/search/drift_search_repository_test.dart` |
| TC-FTS-03（rebuildItemsFts） | `test/features/search/drift_search_repository_test.dart`、`test/core/database/fts/fts_sync_test.dart` |
| TC-LOT-01（多批次扣減僅作用目標批次） | `test/features/items/drift_item_repository_test.dart` |
| TC-BAR-03（兩物品共用條碼） | `test/features/items/drift_item_repository_test.dart` |
| TC-BKP-02（31 天後清理：DB 部分） | `test/features/trash/drift_trash_repository_test.dart` |
| TC-BKP-02（無引用實體檔清除） | `test/core/services/media_file_cleanup_service_test.dart` |
| TC-OCR-01～08 | `test/core/utils/date_ocr_parser_test.dart` |

## 已知限制

* **實機未驗證**：所有測試皆於 Windows 主機的 in-memory／檔案型 SQLite 上執行；
  Android 實機（打包的 SQLite 版本、FTS5 trigram、效能）尚未驗證。
* **identifiers 無 `delete_batch_id` 欄位**（schema v1 限制）：整批還原時以
  `deleted_at` 等於批次時間戳＋目標隸屬批次來比對還原；不同時間點被單獨刪除的
  identifier 不會被誤還原（有測試覆蓋），但同時間戳的邊緣情境依賴時間戳唯一性。
* **item_lots／media 缺 `delete_batch_id` 索引**：schema v1 僅 nodes 與 items 有
  `idx_*_delete_batch`；批次還原對這兩表的查詢在大量資料下可能較慢。
* **容器搬移不寫逐 item log**：`moveNode` 只改節點與 FTS，未為子樹內每個物品補
  `MOVE` 紀錄（物品自身的搬移走 `ItemRepository.moveItem` 才有 log）。
* **PRD 搜尋 KPI 未量測**：PRD §7 的搜尋耗時／命中率 KPI 尚未建立量測機制。
* **purge 政策為全有或全無**：`purgeExpired()` 若遇到「過期節點下仍有作用中／
  未滿 30 天子孫」的不一致狀態（僅可能由直接 SQL 造成），會拋出例外並回滾整個
  交易，不會部分清理。
* **TC-BKP-01／03／04（備份）未實作**：備份功能屬 Phase 4。
* **重開機／安裝更新／快速開機時通知內容可能落後一次**：重開機恢復有
  兩條並存路徑——`flutter_local_notifications` 外掛自身的
  `ScheduledNotificationBootReceiver`（重播排程時已固定的舊內容）與
  自寫 `BootReceiver`（背景引擎重新組成彙整後重排）。開機當下兩者都
  會觸發，先觸發者決定該次通知內容，可能落後一次（時間正確、不會
  重複通知）；App 開啟或回前景後由啟動流程重排即刷新。安裝更新
  （`MY_PACKAGE_REPLACED`）與快速開機（`QUICKBOOT_POWERON`）僅觸發
  外掛路徑，語意與本條相同。
* **從最近清單強制停止的 App 收不到開機廣播**（Android 3.1 起 OS 行
  為，`BOOT_COMPLETED` 不送達已強制停止的 App）：需重新開啟 App 後由
  啟動流程重排每日提醒。

# AI Coding Agent 開發規則（AI_CODING_RULES.md）

本文件適用於 OpenCode、Claude Code、Antigravity、Cursor 等 AI 開發代理。**開始任何任務前請先閱讀並嚴格遵守**；與本規則衝突的捷徑寫法一律視為未完成。

## 1. 技術棧與專案邊界

* **框架**：Flutter（Dart，啟用 strict lint）

* **狀態管理**：`Riverpod`（禁止在 Widget `build()` 直接查詢資料庫或呼叫 HTTP）

* **本地資料庫**：`Drift` + `SQLite >= 3.34`（FTS5 `trigram`）

* **架構分層**：Feature-first Clean Architecture

  ```
  lib/
    core/
      database/      # Drift 表定義、Migrations、FTS5 sync/rebuild
      interfaces/    # OcrService, BarcodeService, BackgroundRemovalService, NfcService
      services/      # BackupService, NotificationService, BarcodeLookupService
      utils/         # DateOcrParser, ImageCompressor, PathHelper
    features/
      home/
      spaces/
      camera_capture/
      items/
      search/
      settings/
  
  ```

* **依賴方向**：`UI (Widget) → Controller/Notifier (Riverpod) → Repository → DAO / Service`。禁止反向上層引用。

## 2. 硬性安全與品質約束（Guardrails）

1. **禁止寫死金鑰或憑證**：BYOK AI API Key 與備份衍生金鑰僅能存於 `flutter_secure_storage`（Android Keystore / iOS Keychain）。嚴禁寫入 `SharedPreferences`、日誌或 ZIP 備份內。

2. **禁止無 Migration 修改 Schema**：任何資料表、欄位、索引異動都必須遞增 `schemaVersion`，補齊升級邏輯與 Migration Test；嚴禁刪庫重建。

3. **禁止略過完整性檢查**：

   * 必須開啟 `PRAGMA foreign_keys = ON`。

   * 寫入 `item_lots.quantity` 必須滿足 `>= 0`。

   * 刪除 `NODE` 或 `ITEM` 時，Repository 必須同步軟刪除關聯的 `identifiers`（因多型關聯無 DB FK）。

   * `NODE` 搬移必須檢查 `SPACE` 不可移入 `SPACE` 下，且不可移入自己或子孫節點。

4. **禁止靜默吞錯誤**：禁止空 `catch {}`、`print()` 除錯殘留、或未實作的 `TODO` 佔位。所有錯誤須轉為明確的領域異常（如 `InvalidMoveException`、`BackupVerificationException`）。

5. **禁止臆測日期與破壞性還原**：

   * OCR 只辨識出年月時回傳 `null`，嚴禁補 `01` 日。

   * 備份還原時，任何解密／SHA-256／`PRAGMA integrity_check` 失敗都必須立即中止，不得覆蓋既有資料庫。

6. **禁止直接將 UI 與原生套件綁死**：所有平台相關能力一律透過 `lib/core/interfaces/` 抽象介面注入，方便 Unit Test Mock 與後續擴充 desktop。

## 3. 必須定義的抽象介面（Capability Interfaces）

AI 實作 Phase 3/5 前，必須先依下列契約建立抽象介面：

```
enum OcrConfidence { high, medium, low }

class ParsedExpiryResult {
  final DateTime? expiryDate;
  final OcrConfidence confidence;
  final bool needsConfirm;
  final String? matchedKeyword;
  const ParsedExpiryResult({
    this.expiryDate,
    required this.confidence,
    this.needsConfirm = true,
    this.matchedKeyword,
  });
}

abstract class OcrService {
  Future<String> extractText(String imagePath);
  ParsedExpiryResult parseExpiry(String rawText);
}

abstract class BarcodeService {
  Future<List<String>> scanFromImage(String imagePath);
}

abstract class BackgroundRemovalService {
  bool get isSupported;
  /// 失敗時必須回傳 null（呼叫端自動回退原圖），不得拋出未捕獲例外中斷建檔
  Future<String?> removeBackground(String imagePath);
}

abstract class NfcService {
  Future<bool> isAvailable();
  Future<String?> readTagUid();
  Future<void> writeDeepLink(String uri);
}

```

## 4. 每個任務必備的測試與 CI 閘門

### 4.1 測試要求

* **Pure Logic（`DateOcrParser`、搜尋路由器、路徑工具）**：Unit Test 覆蓋所有邊界（民國 3 碼 `100–199`、佛曆、閏年、兩位數西元、排除 MFG/LOT、僅年月）。

* **Database / Repository**：使用 **In-Memory SQLite** 測試 `moveNode` 防循環、`delete_batch_id` 整批還原、`item_lots` 扣減、FTS5 trigram + 1–2 字 `LIKE` 查詢與 `rebuildItemsFts()`。

* **Backup**：必須測試「竄改 ZIP 1 byte 拒絕還原」、「密碼錯誤拒絕還原」、「模擬中斷不破壞原資料」。

* **Sync（Phase 4）**：必須測試 `op_id` 冪等重送不重複扣減、`LOT_QTY_DELTA` 下限保護與 `field_versions_json` 合併。

### 4.2 提交前必跑指令（全數綠燈才算完成）

```
dart format --set-exit-if-changed .
flutter analyze
flutter test --coverage
flutter build apk --debug

```

> 若本機環境為 macOS，Phase 5 再追加：`flutter build ios --no-codesign` 與 `flutter build macos --debug`；Windows 再追加：`flutter build windows --debug`。

## 5. 開發批次策略（不要一次生成整個 App）

每次指派給 AI 的任務應限制在 **1 個垂直模組或 1 個 Service**，並依序推進：

1. **Sprint 0**：100 張實拍照片 OCR 基準測試腳本 + `sqlite3` `trigram` 兩字查詢驗證。

2. **Phase 1**：Drift Schema + Migration + `moveNode` + `item_lots` + `inventory_logs` + FTS5（含測試）。

3. **Phase 2**：空間/容器/物品 UI（網格＋條列）+ 每日彙整通知 + 重開機排程恢復（含 Widget Test）。

4. **Phase 3**：`OcrService` + `BarcodeService` + `barcode_cache` + 人工確認頁（含測試）。

5. **Phase 4**：`BackupService`（ZIP + SHA-256；雲端 Argon2id + AES-256-GCM）+ Excel/CSV 匯入匯出（含測試）。

6. **Phase 5**：去背、陳列視圖、PDF 報表、NFC、BYOK AI、桌面三欄佈局、Supabase 家庭同步。

## 6. AI 任務完成的 Definition of Done（DoD）

AI 完成每一個任務後，**必須**用以下格式回報，缺一不可：

1. **已新增／修改檔案清單**（含簡短職責說明）。

2. **新增或更新的測試案例與執行結果**（列出 `flutter analyze` 與 `flutter test` 的實際輸出摘要）。

3. **資料庫或介面影響**（是否變更 `schemaVersion`？是否影響 Capability Interface？）。

4. **已知限制或待確認事項**（若有無法於目前環境驗證的實機項目，明確列出，不偽裝已通過）。
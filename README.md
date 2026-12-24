# my_home_inventory (Phase 1 Skeleton)

居家物品與效期管理 App — Phase 1 專案骨架與已通過 SQLite 3.40.1 驗證的資料庫 / OCR 核心。

## 已完成並驗證
- `lib/core/database/schema_sql.dart`：SQLite v1 完整 DDL（10 張核心表、`CHECK` 約束、partial unique index、FTS5 `trigram`、`trg_items_after_soft_delete` 與 `rebuildItemsFts`）。
- `lib/core/utils/date_ocr_parser.dart`：支援西元 4/2 碼、民國 3 碼 `100–199`、佛曆 `2500–2699`、關鍵字優先並排除 MFG/LOT、信心等級與僅年月回傳 `null`。
- `lib/core/interfaces/capability_interfaces.dart`：平台能力抽象介面。
- `tools/test_db_and_ocr.py`：已在 SQLite 3.40.1 實際通過 `TC-DB-01~03`、`TC-FTS-01~03`、`TC-LOT-01`、`TC-BAR-03` 與 `TC-OCR-01~08`。

## 在本機繼續開發與驗證
```bash
flutter pub get
dart format --set-exit-if-changed .
flutter analyze
flutter test --coverage
python3 tools/test_db_and_ocr.py
```

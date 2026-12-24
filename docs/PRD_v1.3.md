# 居家物品與效期管理 App — MVP 產品規格書（PRD v1.3 終極融合版）

- **文件版本**：v1.3（融合 v1.2 範圍收斂與 ChatGPT 技術審查意見）
- **建立日期**：2026-12-24
- **參考競品**：[Find my stuff: Home inventory](https://play.google.com/store/apps/details?id=com.miquelcms.homeorganizer&hl=zh_TW)（Android，階層庫存與硬體標籤）與 [深藏（Stashlight）](https://sonaorbit.app/deepstash/zh-Hant/blog/home-inventory-fridge-expiry-tracker-iphone/)（iOS，拍照建檔與台灣效期管家）
- **配套文件**：`DATABASE_DESIGN.md`、`AI_CODING_RULES.md`

---

## 1. 產品願景與核心定位

### 1.1 解決的核心問題
多數使用者嘗試用試算表或備忘錄管理家中物品，最後都放棄在「建檔太麻煩（手動打字與抄日期）」與「找不到東西時翻箱倒櫃」。本產品以**單一核心實體「物品（Item）」**統一管理位置、數量、效期批次、照片、價格、保固與回憶，不把「居家收納」與「食品效期」拆成兩套割裂功能。

### 1.2 平台與階段策略
- **MVP（Phase 1）**：Android + iPhone **單人、離線優先（Offline-first）**（若開發人力有限，可先完成 Android 實機驗證後再同步跑通 iOS）。
- **後續階段**：Phase 2 補齊連續掃描、個人加密雲端備份與含圖 Excel 匯出；Phase 3 補齊 PDF 報表、發票附件、去背、陳列視圖、NFC、物品回憶與 BYOK AI；Phase 4 擴充 **macOS（iMac）/ Windows 桌面版**與**家庭多人即時同步**。

### 1.3 產品差異化主張
1. **單一相機畫面整合辨識**：同畫面執行拍照、Barcode/QR 掃描與裝置端 OCR 效期辨識（支援西元、兩位數西元、台灣民國年 3 碼 `100–199`、泰國佛曆 `2500–2699`）。
2. **個人條碼快取（Local-first）**：彌補開放資料庫（如 Open Food Facts）對台灣在地商品覆蓋率不足的問題；手動命名一次後本機永久記憶。
3. **多批次效期管理（Item Lots）**：同一品項（如鮮奶）可同時記錄多筆不同數量與到期日的批次，避免左滑「用完」誤刪其他批次。
4. **資料自主與預留協作架構**：免帳號、本機 SQLite 離線運作＋本機 ZIP 備份；全資料表採用 UUID 主鍵與軟刪除時間戳，支援未來無痛遷移至家庭共用。

---

## 2. 使用者故事（User Stories）

| 編號 | 角色 | 使用者故事 | 階段 | 驗收重點 |
| :--- | :--- | :--- | :--- | :--- |
| US-01 | 採買者 | 買菜回家時開啟相機，拍照同時掃條碼與讀包裝到期日；Phase 2 支援連續掃描批次入庫。 | MVP 單拍 / P2 連續 | OCR 依關鍵字判讀（排除 MFG/LOT），一律標記 `needs_confirm` 與信心等級（高/中/低）。 |
| US-02 | 採買者 | 掃到資料庫查不到的台灣商品，手動輸入一次品名後，下次掃同條碼自動帶出。 | MVP | 寫入 `barcode_cache`（`source='USER'`），優先權高於外部資料庫，離線可命中。 |
| US-03 | 煮飯者 | 打開首頁即可看到「已過期、快到期、低庫存」行動卡片，左滑標記該批次用完、右滑明天再提醒。 | MVP | 扣減僅影響該批次 `item_lots`；支援 Undo Snackbar 與 1–30 天自訂提醒天數。 |
| US-04 | 收納者 | 建立「主臥室 → 衣櫃 → 收納盒 → 冬季毛衣」多層級位置，隨時搬移物品或整箱移動。 | MVP | 支援無限層級巢狀容器；禁止 `SPACE` 移入 `SPACE` 下方；防循環參照檢查。 |
| US-05 | 健忘族 | 出門前打字或使用系統語音聽寫查詢「護照」「電池」，立即顯示完整位置路徑與總剩餘量。 | MVP | 3 字以上走 FTS5 trigram，1–2 字走 `LIKE`；1,000 件物品下回應 `< 100ms`。 |
| US-06 | 盤點者 | 檢視同一商品的異動歷史（新增、搬移、扣減、復原），並在誤掃重複商品時手動合併。 | MVP 紀錄 / P2 合併 | 透過 `inventory_logs` 完整記錄每次數量與位置異動。 |
| US-07 | 搬家者 | 印出搬家箱 QR 標籤或貼上 NFC 貼紙，手機一掃／一靠直達容器內容。 | P3 | 支援自訂 QR/NFC Deep Link（`myhome://node/{id}`）；桌面版自動隱藏 NFC。 |
| US-08 | 3C 買家 | 把發票、說明書 PDF 與保固卡直接附在物品上，隨備份打包還原。 | P3 | 支援 PDF 附件，不限數量（建議壓縮以節省空間）。 |
| US-09 | 盤點者 | 匯出含縮圖的 Excel（.xlsx）或 PDF 報表；也支援 CSV/Excel 批次匯入舊清單。 | P2 匯出匯入 / P3 PDF | Excel/PDF 含縮圖、數量、單價與總金額；匯入前提供欄位預覽與錯誤列報告。 |
| US-10 | 重視隱私者 | 免註冊即可離線使用並匯出本機 ZIP 備份；Phase 2 可開啟加密雲端備份。 | MVP 本機 / P2 雲端 | 本機 ZIP 含 SHA-256 校驗；雲端備份採 Argon2id + AES-256-GCM 加密，超過 30 天未備份提醒。 |

---

## 3. 頁面清單與資訊架構

底部採用 **4 個核心分頁＋中央浮動相機鍵（FAB）**（桌面端於 Phase 4 自動切換為左側 `NavigationRail`＋三欄分割視窗）：

1. **首頁（今日動態）**：頂部搜尋列（含系統鍵盤語音入口）、今日待辦區（過期／快到期／低庫存卡片，支援左滑用完、右滑延後）、最近瀏覽與快速新增範本。
2. **空間與容器（總覽）**：分組清單與空間卡片、顯示物品數與容器總價值（P3）、新增空間（8 大範本：冰箱、儲藏室、書架、衣櫃、藥箱、搬家箱、收藏櫃、自訂）。
3. **容器內容頁**：麵包屑導覽、視圖切換（MVP：網格／條列；P3：陳列自由拖曳底圖）、條列支援快速加減數量與批次展開、排序與篩選列。
4. **相機建檔頁（FAB）**：單拍建檔（MVP）／連續掃描批次入庫（P2）；同畫面偵測 Barcode/QR 與日期 OCR；顯示 OCR 信心等級徽章；支援從相簿選圖。
5. **批次確認佇列頁（P2）**：檢視連續掃描清單、微調品名與黃標「請確認」到期日後一鍵入庫。
6. **物品詳情與編輯頁**：照片輪播、**多批次效期清單（`item_lots`）**、低庫存門檻、所在位置搬移、動態欄位開關、標籤、異動紀錄（`inventory_logs`）、附件區（P3）、物品回憶（P3）、分享與軟刪除。
7. **搜尋與篩選頁**：即時全文檢索（3 字以上 FTS5 trigram、1–2 字 `LIKE`）、多條件篩選面板、已儲存篩選器（P3）。
8. **設定與備份中心**：到期提醒規則（每日彙整通知＋重開機排程恢復）、欄位顯示偏好、儲存空間與孤兒檔案清理、本機 ZIP 備份還原（P2：雲端加密備份）、CSV/Excel 匯出匯入、最近刪除（30 天）、FTS5 索引重建、BYOK AI 設定（P3）、匿名統計開關（預設關閉）、語言與主題。

---

## 4. 功能優先級矩陣（個人全功能免費）

所有個人功能 **100% 免費、無廣告、不鎖空間數與照片數**；以下分期僅代表**開發與上線順序**：

| 優先級 | 階段 | 功能項目 | 備註 |
| :--- | :--- | :--- | :--- |
| **P0** | Phase 1 (MVP) | 階層空間／容器／物品 CRUD＋防循環搬移＋`SPACE` 階層限制 | 詳見 `DATABASE_DESIGN.md` |
| **P0** | Phase 1 (MVP) | `item_lots` 多批次效期與數量＋`min_quantity` 低庫存門檻 | `CHECK (quantity >= 0)` |
| **P0** | Phase 1 (MVP) | `inventory_logs` 異動紀錄表 | 追蹤新增／搬移／用完／調整／還原 |
| **P0** | Phase 1 (MVP) | 8 大空間範本＋動態欄位顯示開關 | 隱藏欄位不刪除已存值 |
| **P0** | Phase 1 (MVP) | 單拍建檔＋條碼掃描＋台灣在地效期 OCR（含信心等級） | 一律人工確認 |
| **P0** | Phase 1 (MVP) | 個人條碼快取＋Open Food Facts / Open Library 查詢 | 使用者覆寫值優先 |
| **P0** | Phase 1 (MVP) | 網格／條列視圖＋快速加減／左滑用完（含 Undo） | 僅扣減該批次 |
| **P0** | Phase 1 (MVP) | 每日彙整到期推播＋首頁待辦卡片＋重開機排程恢復 | 避免超過 OS 排程上限 |
| **P0** | Phase 1 (MVP) | 中文搜尋（FTS5 trigram + 1–2 字 `LIKE`）＋最近刪除（30 天）＋整批還原 | 含 `delete_batch_id` 與 FTS 重建 |
| **P0** | Phase 1 (MVP) | 本機 ZIP 備份與還原（SHA-256 校驗＋損毀拒絕） | MVP 不加密，明確提示含個人資料 |
| **P1** | Phase 2 | 連續掃描批次確認佇列 | 提升採買建檔意願 |
| **P1** | Phase 2 | 個人雲端加密備份（Google Drive `appDataFolder` / iCloud） | Argon2id + AES-256-GCM AEAD |
| **P1** | Phase 2 | CSV/Excel 匯入與含圖 Excel（.xlsx）匯出＋重複物品合併 | 開發前先驗證套件插圖能力 |
| **P2** | Phase 3 | PDF 含縮圖報表、容器總價值統計、發票/說明書 PDF 附件 | 保險理賠與資產估算 |
| **P2** | Phase 3 | 去背（依平台原生實作）、陳列視圖、NFC 直達、已儲存篩選、物品回憶 | 進階生活體驗 |
| **P2** | Phase 3 | AI 輔助命名與同義詞搜尋（BYOK 自備 API Key） | 僅存 Keystore / Keychain |
| **P3** | Phase 4 | macOS / Windows 桌面版（NavigationRail、拖曳上傳、快捷鍵、QR 列印） | 另實作桌面 OCR 橋接 |
| **P3** | Phase 4 | 家庭共享與多人即時同步（Supabase） | 上線前重新評估後端成本 |

---

## 5. 免費策略與風險透明化

- **核心承諾**：**個人單機功能永久免費、零廣告、無功能鎖定**。
- **第三方依賴風險揭露**（不做不實「永遠零成本」承諾）：
  - SQLite / 本機 OCR：無 API 費用，但有開發維護與裝置效能成本。
  - Open Food Facts / Open Library：免費開放但存在限流與台灣商品覆蓋率限制，由本機個人條碼快取緩解。
  - Google Drive / iCloud：使用使用者自己的雲端空間，零開發者儲存費，但受 API 配額與平台帳號限制。
  - BYOK AI：使用者自付 API 費用，直連廠商不經開發者伺服器。
  - **家庭同步後端（Phase 4，候選 Supabase）**：免費方案額度由所有家庭共用（約 500 MB DB、1 GB 檔案，閒置一週會暫停），正式對外開放多人同步前應編列付費方案預算或改用自架/雲端成本模式。

---

## 6. 核心規格：OCR、平台抽象介面、備份安全與家庭同步

### 6.1 台灣在地效期 OCR 規則（`DateOcrParser`）
- **預處理**：全形轉半形、統一分隔符（`.`、`/`、`-`、`年/月/日`、空白）。
- **支援格式**：
  - 西元 4 碼年：`2026.12.01`、`2026-12-01`、`2026年12月1日`、`20261201`。
  - 西元 2 碼年：`26.12.01` → 補 `2000`（合理範圍 `2000–2099`）。
  - 台灣民國年：**僅限 3 碼 `100–199`**（如 `115.12.01`、`民國115年12月1日`）→ `+1911` 轉西元；避免與兩位數西元混淆。
  - 泰國佛曆：`2500–2699`（如 `2569.12.01`）→ `-543` 轉西元。
  - 只印年月（如 `2026.12`）：回傳 `null`，不擅自補 `01` 日。
- **關鍵字優先與排除規則**：
  - **優先候選（EXP）**：`有效期限`、`有效日期`、`賞味期限`、`保存期限至`、`EXP`、`BEST BEFORE`、`BBE`、`USE BY`。
  - **明確排除**：`製造日期`、`生產日期`、`MFG`、`MFD`、`批號`、`LOT`。
  - 若只有製造日期＋保存期限（如「18 個月」）：回傳建議推算到期日並標註低信心。
  - 無關鍵字且出現多個合法日期：預設建議較晚者，但標註**低信心**。
- **信心等級（`OcrConfidence`）**：
  - `HIGH`：有明確 EXP 關鍵字且緊鄰合法日期。
  - `MEDIUM`：單一合法日期但無關鍵字。
  - `LOW`：多個無關鍵字日期、混合曆法或僅由製造日推算。
  - 所有 OCR 結果一律設 `expiry_needs_confirm = 1`，經使用者確認後才歸 `0`。

### 6.2 跨平台能力抽象介面（Capability Interfaces）
核心業務層嚴禁直接依賴 ML Kit / Apple Vision / NFC 套件，必須透過介面注入：
- `OcrService`：Android（ML Kit 中文）／iOS & macOS（Apple Vision）／Windows（Windows OCR 或 Tesseract）。
- `BarcodeService`：Android & iOS（ML Kit）／桌面（USB 掃描槍鍵盤輸入或 ZXing/視訊鏡頭）。
- `BackgroundRemovalService`（P3）：Android（ML Kit Subject Segmentation）／iOS & macOS（Apple Vision）。
- `NfcService`（P3）：偵測 `isAvailable()`，不支援平台自動隱藏入口。

### 6.3 備份與還原安全流程
- **MVP 本機備份**：`SQLite VACUUM INTO` 快照 + `media/` + `manifest.json` → 打包 ZIP → 計算各檔 SHA-256 → 明確警示「本機 ZIP 未加密，內含個人資料」。
- **Phase 2 雲端加密備份**：`Create ZIP` → **`Argon2id`（由使用者備份密碼衍生金鑰）+ `AES-256-GCM`（認證加密 AEAD，防同時竄改資料與 manifest）** → 上傳至暫存檔 → 驗證完成後才取代正式檔。
- **還原順序**：先解密 → 驗證 manifest 與檔案 SHA-256 → 暫存目錄開啟 DB 並執行 `PRAGMA integrity_check` → 全數通過才原子性替換正式資料。任何步驟失敗立即中止，絕不破壞原有資料。
- **金鑰原則**：不把備份密碼寫進 ZIP 或偏好設定；明確提示遺失密碼無法復原。

### 6.4 家庭共用同步與衝突政策（Phase 4）
- **單機轉家庭遷移程序（`household_id` Migration）**：
  1. 使用者登入並建立或加入家庭後，系統建立新的 `household_id`。
  2. 在單一 Transaction 中，將本機所有未歸屬的 `nodes`、`items`、`item_lots`、`media`、`tags`、`item_tags`、`barcode_cache` 填入 `household_id`，`sync_status` 標記為 `'PENDING_UPLOAD'`。
  3. 依外鍵相依順序（`nodes` → `items` → `item_lots` → `tags` → `item_tags` → `media`）寫入 `sync_outbox` 並啟動首次全量上傳。
- **冪等性**：每筆 Outbox 操作帶唯一 `op_id`（UUID），伺服器記錄已處理 `op_id`，重送絕不重複扣減。
- **數量併發**：以 `LOT_QTY_DELTA` 送出差值（例如 `-1`），伺服器原子加減且結果**不得小於 0**。
- **欄位衝突**：以伺服器指派的 `field_versions_json` 做欄位層級 Last-Write-Wins（不依賴可能不準確的裝置時鐘）。
- **刪除 vs. 離線修改衝突政策**：預設採**「保留待決策（Conflict Queue）」或「軟刪除優先＋可於最近刪除一鍵復原」**；`VIEWER` 角色在後端 RLS 層直接拒絕寫入。

---

## 7. 關鍵成功指標（KPI）與隱私

- **建檔效率**：條碼命中快取時中位數 `< 10 秒`；首次手動命名另行量測；連續掃描（P2）單件平均 `< 4 秒`。
- **搜尋效能**：1,000 件物品下搜尋 `< 100ms`（含兩字中文查詢）。
- **備份可靠度**：備份還原成功率 ≥ `99.9%`。
- **活躍指標**：Day-7 留存率 > 25%、建檔 > 10 件比例 > 40%、曾備份比例 > 50%、商店評分 ≥ 4.7。
- **量測與隱私**：所有事件統計預設關閉（opt-in），僅記錄匿名次數與耗時，不傳送品名、照片或位置。

---

## 8. 驗收測試案例總表（Automated Testing）

| 測試 ID | 層級 | 測試情境／輸入 | 預期結果 |
| :--- | :--- | :--- | :--- |
| TC-OCR-01 | Unit | `"有效日期 115.12.01"` | `2026-12-01`、`confidence == HIGH`、`needsConfirm == true` |
| TC-OCR-02 | Unit | `"EXP 2569/05/20"` | `2026-05-20`（佛曆 -543） |
| TC-OCR-03 | Unit | `"MFG 2026.01.10 EXP 2027.01.09"` | `2027-01-09`（關鍵字優先） |
| TC-OCR-04 | Unit | `"2024.02.29"` vs `"2026.02.29"` | 前者合法、後者回傳 `null` |
| TC-OCR-05 | Unit | `"26.08.15"` | `2026-08-15`、`MEDIUM` |
| TC-OCR-06 | Unit | `"賞味期限 2026.12"` | `null`（不補 `01` 日） |
| TC-OCR-07 | Unit | `"MFG 2026.12.01 EXP 2027.12.01 LOT 2028.01.01"` | 排除 MFG 與 LOT，正確回傳 `2027-12-01` |
| TC-OCR-08 | Unit | `"製造日期 2026.01.10 保存期限 18 個月"` | 建議推算 `2027-07-10`、`confidence == LOW` |
| TC-DB-01 | DB | 將父容器 B（含 3 層子孫）從 A 移至 C | 所有子孫 `material_path` 與 `items_fts.location_path` 正確更新 |
| TC-DB-02 | DB | 嘗試將容器 A 移至自己或子容器 B 下，或將 `SPACE` 移入 `SPACE` | 拋出 `InvalidMoveException`，DB 狀態不變 |
| TC-DB-03 | DB | 整批刪除含物品容器後還原 | 同 `delete_batch_id` 之容器與物品全數復原 |
| TC-FTS-01 | DB | 修改容器名稱後搜尋該容器下物品 | 索引即時反映新位置名稱，舊名稱查無 |
| TC-FTS-02 | DB | 品名「中華民國護照」查詢「護照」 | 1–2 字走 `LIKE` 成功查得 |
| TC-FTS-03 | DB | 執行 `rebuildItemsFts()` | 清空後完整重建索引，筆數與未刪除物品一致 |
| TC-LOT-01 | DB | 同一鮮奶含兩筆不同到期日批次 | 總量正確加總，左滑用完僅扣減目標批次 |
| TC-BAR-01 | Unit | 離線掃描快取條碼／使用者覆寫外部名稱 | 不打網路且永遠回傳 `source='USER'` |
| TC-BAR-03 | DB | 兩項物品共用相同商品條碼 | 兩筆皆可儲存，掃描時列出供選擇 |
| TC-BKP-01 | Integration | 竄改 ZIP 1 byte 後還原 | 校驗失敗，拒絕還原且原資料不變 |
| TC-BKP-02 | Integration | 刪除物品 31 天後執行清理 | DB（含 lots/media/tags/FTS）與無引用實體檔皆清除 |
| TC-BKP-03 | Integration | 備份期間模擬強制中斷 | 既有 DB 與舊版備份檔不受破壞 |
| TC-BKP-04 | Integration | 雲端加密備份還原輸入錯誤密碼 | 解密失敗拒絕還原，原資料不變 |
| TC-UI-01 | Widget | 關閉「保固期」欄位顯示 | UI 隱藏欄位，但原本儲存值仍保留 |
| TC-SYNC-01 | Integration | 離線改不同欄位後連線合併 | 依 `field_versions_json` 合併兩邊修改 |
| TC-SYNC-02 | Integration | 兩家人同時 `LOT_QTY_DELTA -1` 且重送同 `op_id` | 庫存精準扣減為 0，重送不重複扣減 |
| TC-AUTH-01 | Security | 家庭 X 存取家庭 Y 資料／`VIEWER` 嘗試刪除 | RLS 直接拒絕 |
| TC-PLAT-01 | Widget | Windows/macOS 寬螢幕（> 1024px）開啟 | 切換三欄佈局、隱藏 NFC、啟用 `Ctrl/Cmd+K` |

---

## 9. 開發階段順序（Sprint 0 → Phase 5）

- **Sprint 0（技術驗證）**：蒐集 100 張台灣實拍商品包裝（點陣噴印、反光、曲面）量測 OCR 正確率；驗證 `sqlite3` `trigram` 打包與兩字中文搜尋效能。
- **Phase 1（資料庫與核心邏輯）**：專案骨架、Drift Schema、Migration、`inventory_logs`、`item_lots`、FTS5 Trigger/Rebuild、`moveNode`、Unit/DB Test。
- **Phase 2（主要 UI 與通知）**：首頁、空間／容器、網格／條列、物品詳情、搜尋篩選、每日彙整通知與重開機恢復、Widget Test。
- **Phase 3（相機與智慧建檔）**：Capability Interfaces、拍照／Barcode/QR／OCR、個人條碼快取、人工確認畫面。
- **Phase 4（備份與匯出）**：本機 ZIP + SHA-256、雲端 Argon2id + AES-256-GCM、Excel/CSV 匯入匯出、重複物品合併。
- **Phase 5（進階與跨平台）**：去背、陳列視圖、PDF 報表、NFC、BYOK AI、macOS/Windows 桌面版、Supabase 家庭共用。

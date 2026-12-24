# 居家物品與效期管理 App — SQLite 資料庫設計（DATABASE_DESIGN.md）

- **資料庫引擎**：SQLite **≥ 3.34**（打包支援 FTS5 `trigram` tokenizer）
- **ORM**：Flutter `Drift`
- **主鍵策略**：業務實體統一採 UUIDv4 字串主鍵（`barcode_cache`、`item_tags`、`household_members` 採自然/複合主鍵）
- **時間格式**：時間戳一律使用 `INTEGER`（Unix Epoch 毫秒 UTC）；純日期一律使用 `TEXT` ISO-8601 `'YYYY-MM-DD'`

---

## 1. 全域 PRAGMA 初始化設定

每次開啟資料庫連線時必執行：

```sql
PRAGMA foreign_keys = ON;
PRAGMA journal_mode = WAL;
PRAGMA synchronous = NORMAL;
PRAGMA busy_timeout = 5000;
```

---

## 2. 核心資料表 DDL（Schema v1 — MVP 單機版）

```sql
-- ============================================================================
-- 1. nodes：空間與巢狀容器
-- 業務規則：
--   - node_type = 'SPACE' 時，parent_id 必須為 NULL（禁止 SPACE 嵌入 SPACE）
--   - material_path 格式固定為 '/<id1>/<id2>/'（含頭尾斜線，利於前綴匹配）
-- ============================================================================
CREATE TABLE nodes (
  id TEXT PRIMARY KEY NOT NULL,
  parent_id TEXT REFERENCES nodes(id) ON DELETE RESTRICT,
  name TEXT NOT NULL,
  node_type TEXT NOT NULL CHECK (node_type IN ('SPACE', 'CONTAINER')),
  template_type TEXT NOT NULL CHECK (
    template_type IN ('FRIDGE', 'PANTRY', 'BOOKSHELF', 'CLOSET', 'MEDS', 'MOVING_BOX', 'COLLECTION', 'CUSTOM')
  ),
  material_path TEXT NOT NULL,
  icon_name TEXT,
  color_hex TEXT,
  background_image_path TEXT,
  sort_order INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  delete_batch_id TEXT,
  CHECK (node_type != 'SPACE' OR parent_id IS NULL)
);
CREATE INDEX idx_nodes_parent ON nodes(parent_id) WHERE deleted_at IS NULL;
CREATE INDEX idx_nodes_path ON nodes(material_path) WHERE deleted_at IS NULL;
CREATE INDEX idx_nodes_delete_batch ON nodes(delete_batch_id) WHERE delete_batch_id IS NOT NULL;

-- ============================================================================
-- 2. items：品項主表（描述「是什麼、放哪裡」，不直接存單一數量/到期日）
-- ============================================================================
CREATE TABLE items (
  id TEXT PRIMARY KEY NOT NULL,
  node_id TEXT NOT NULL REFERENCES nodes(id) ON DELETE RESTRICT,
  name TEXT NOT NULL,
  barcode TEXT,
  unit TEXT,
  min_quantity REAL CHECK (min_quantity IS NULL OR min_quantity >= 0),
  remind_days_before INTEGER CHECK (remind_days_before IS NULL OR remind_days_before BETWEEN 1 AND 30),
  currency TEXT NOT NULL DEFAULT 'TWD',
  warranty_date TEXT,
  loaned_to TEXT,
  loaned_date TEXT,
  notes TEXT,
  memory_note TEXT,
  url TEXT,
  custom_fields_json TEXT,
  layout_x REAL CHECK (layout_x IS NULL OR (layout_x >= 0.0 AND layout_x <= 1.0)),
  layout_y REAL CHECK (layout_y IS NULL OR (layout_y >= 0.0 AND layout_y <= 1.0)),
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  delete_batch_id TEXT
);
CREATE INDEX idx_items_node ON items(node_id) WHERE deleted_at IS NULL;
CREATE INDEX idx_items_barcode ON items(barcode) WHERE barcode IS NOT NULL AND deleted_at IS NULL;
CREATE INDEX idx_items_delete_batch ON items(delete_batch_id) WHERE delete_batch_id IS NOT NULL;

-- ============================================================================
-- 3. item_lots：批次表（同一品項的多筆數量、單價與不同到期日）
-- ============================================================================
CREATE TABLE item_lots (
  id TEXT PRIMARY KEY NOT NULL,
  item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
  quantity REAL NOT NULL DEFAULT 1 CHECK (quantity >= 0),
  price REAL CHECK (price IS NULL OR price >= 0),
  purchase_date TEXT,
  expiry_date TEXT,
  expiry_needs_confirm INTEGER NOT NULL DEFAULT 0 CHECK (expiry_needs_confirm IN (0, 1)),
  ocr_confidence TEXT CHECK (ocr_confidence IS NULL OR ocr_confidence IN ('HIGH', 'MEDIUM', 'LOW')),
  snooze_until TEXT,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  delete_batch_id TEXT
);
CREATE INDEX idx_lots_item ON item_lots(item_id) WHERE deleted_at IS NULL;
CREATE INDEX idx_lots_expiry ON item_lots(expiry_date) WHERE expiry_date IS NOT NULL AND deleted_at IS NULL;

-- ============================================================================
-- 4. inventory_logs：物品異動稽核紀錄
-- ============================================================================
CREATE TABLE inventory_logs (
  id TEXT PRIMARY KEY NOT NULL,
  item_id TEXT NOT NULL,
  lot_id TEXT,
  action_type TEXT NOT NULL CHECK (
    action_type IN ('CREATE', 'UPDATE', 'MOVE', 'CONSUME', 'RESTOCK', 'ADJUST', 'MERGE', 'SOFT_DELETE', 'RESTORE')
  ),
  quantity_delta REAL,
  from_node_id TEXT,
  to_node_id TEXT,
  note TEXT,
  actor_id TEXT,                         -- Phase 4 對應家庭成員 user_id
  created_at INTEGER NOT NULL
);
CREATE INDEX idx_logs_item_time ON inventory_logs(item_id, created_at DESC);

-- ============================================================================
-- 5. media：照片與附件（含軟刪除，供 30 天後清理實體檔案）
-- ============================================================================
CREATE TABLE media (
  id TEXT PRIMARY KEY NOT NULL,
  item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
  file_path TEXT NOT NULL,               -- 相對於 App 私有目錄
  thumb_path TEXT,
  original_path TEXT,                    -- 去背前原圖
  media_type TEXT NOT NULL CHECK (media_type IN ('IMAGE', 'PDF_ATTACHMENT')),
  size_bytes INTEGER NOT NULL DEFAULT 0 CHECK (size_bytes >= 0),
  is_primary INTEGER NOT NULL DEFAULT 0 CHECK (is_primary IN (0, 1)),
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  delete_batch_id TEXT
);
CREATE INDEX idx_media_item ON media(item_id) WHERE deleted_at IS NULL;
CREATE INDEX idx_media_deleted ON media(deleted_at) WHERE deleted_at IS NOT NULL;

-- ============================================================================
-- 6. identifiers：自製 QR 與 NFC 標籤（商品條碼存 items.barcode，不放此處）
-- 注意：target_type/target_id 為多型關聯，必須在 Repository 層驗證目標存在性
-- ============================================================================
CREATE TABLE identifiers (
  id TEXT PRIMARY KEY NOT NULL,
  target_type TEXT NOT NULL CHECK (target_type IN ('NODE', 'ITEM')),
  target_id TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('QR', 'NFC_UID')),
  code_value TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
CREATE UNIQUE INDEX uq_identifiers_active ON identifiers(kind, code_value) WHERE deleted_at IS NULL;
CREATE INDEX idx_identifiers_target ON identifiers(target_type, target_id) WHERE deleted_at IS NULL;

-- ============================================================================
-- 7. barcode_cache：個人條碼快取（離線優先）
-- ============================================================================
CREATE TABLE barcode_cache (
  barcode TEXT PRIMARY KEY NOT NULL,
  product_name TEXT NOT NULL,
  brand TEXT,
  default_category TEXT,
  source TEXT NOT NULL CHECK (source IN ('USER', 'OPEN_FOOD_FACTS', 'OPEN_LIBRARY', 'GOOGLE_BOOKS')),
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);

-- ============================================================================
-- 8. tags & item_tags：標籤與多對多關聯
-- ============================================================================
CREATE TABLE tags (
  id TEXT PRIMARY KEY NOT NULL,
  name TEXT NOT NULL,
  color_hex TEXT,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
CREATE UNIQUE INDEX uq_tags_name_active ON tags(name) WHERE deleted_at IS NULL;

CREATE TABLE item_tags (
  item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
  tag_id TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  PRIMARY KEY (item_id, tag_id)
);

-- ============================================================================
-- 9. saved_filters：已儲存篩選器（Phase 3）
-- ============================================================================
CREATE TABLE saved_filters (
  id TEXT PRIMARY KEY NOT NULL,
  name TEXT NOT NULL,
  filter_json TEXT NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);

-- ============================================================================
-- 10. items_fts：全文檢索衍生索引（FTS5 trigram）
-- 注意：trigram 最小查詢長度為 3 字元；1–2 字中文查詢必須改用 LIKE
-- ============================================================================
CREATE VIRTUAL TABLE items_fts USING fts5(
  item_id UNINDEXED,
  name,
  notes,
  tag_names,
  location_path,
  tokenize = 'trigram'
);
```

---

## 3. FTS5 索引維護、Trigger 與完整重建 SQL

`items_fts` 被定義為**可隨時重建的衍生索引**。由於 `location_path` 與 `tag_names` 跨多張表，建議同時採用「基礎 Trigger」＋「Repository 層同步 helper」並在設定頁提供「重建搜尋索引」按鈕。

### 3.1 完整重建索引（`rebuildItemsFts()`）
```sql
BEGIN TRANSACTION;

DELETE FROM items_fts;

WITH RECURSIVE node_breadcrumb(id, full_path) AS (
  SELECT id, name
  FROM nodes
  WHERE parent_id IS NULL AND deleted_at IS NULL
  UNION ALL
  SELECT n.id, nb.full_path || ' / ' || n.name
  FROM nodes n
  JOIN node_breadcrumb nb ON n.parent_id = nb.id
  WHERE n.deleted_at IS NULL
)
INSERT INTO items_fts (item_id, name, notes, tag_names, location_path)
SELECT
  i.id,
  i.name,
  COALESCE(i.notes, ''),
  COALESCE((
    SELECT GROUP_CONCAT(t.name, ' ')
    FROM item_tags it
    JOIN tags t ON t.id = it.tag_id AND t.deleted_at IS NULL
    WHERE it.item_id = i.id AND it.deleted_at IS NULL
  ), ''),
  COALESCE((SELECT nb.full_path FROM node_breadcrumb nb WHERE nb.id = i.node_id), '')
FROM items i
WHERE i.deleted_at IS NULL;

COMMIT;
```

### 3.2 搜尋查詢路由規則（SQL）
- **查詢長度 ≥ 3 個字元**（經跳脫特殊字元並以雙引號包覆）：
```sql
SELECT i.*
FROM items_fts f
JOIN items i ON i.id = f.item_id
WHERE items_fts MATCH :escapedPhrase
  AND i.deleted_at IS NULL
LIMIT 100;
```
- **查詢長度 1–2 個字元**（如「護照」「電池」）：
```sql
SELECT DISTINCT i.*
FROM items i
LEFT JOIN item_tags it ON it.item_id = i.id AND it.deleted_at IS NULL
LEFT JOIN tags t ON t.id = it.tag_id AND t.deleted_at IS NULL
JOIN nodes n ON n.id = i.node_id AND n.deleted_at IS NULL
WHERE i.deleted_at IS NULL
  AND (
    i.name LIKE '%' || :q || '%'
    OR COALESCE(i.notes, '') LIKE '%' || :q || '%'
    OR COALESCE(t.name, '') LIKE '%' || :q || '%'
    OR n.name LIKE '%' || :q || '%'
  )
LIMIT 100;
```

### 3.3 `items` 即時軟刪除／還原 Trigger 範例
```sql
CREATE TRIGGER trg_items_after_soft_delete
AFTER UPDATE OF deleted_at ON items
WHEN NEW.deleted_at IS NOT NULL AND OLD.deleted_at IS NULL
BEGIN
  DELETE FROM items_fts WHERE item_id = NEW.id;
END;
```
> 註：凡執行「容器改名」、「搬移容器」、「增刪標籤」或「還原物品」，Repository 必須在同一 Transaction 內呼叫 `syncItemFts(itemId)` 或 `syncSubtreeFts(nodeId)`，避免位置路徑不同步。

---

## 4. 核心交易操作（Repository 層規則）

### 4.1 移動容器防循環演算法（`moveNode(nodeId, newParentId)`）
1. 驗證 `node` 存在且未軟刪除。
2. 若 `node.node_type == 'SPACE'` 且 `newParentId != NULL`，拋出 `InvalidMoveException`。
3. 若 `nodeId == newParentId`，拋出 `InvalidMoveException`。
4. 若 `newParentId != NULL`，查詢 `newParent.material_path`；若包含 `'/' || nodeId || '/'`，代表移入自身子孫，拋出 `InvalidMoveException`。
5. 計算 `oldPrefix = node.material_path` 與 `newPrefix = (newParentId == NULL ? '/' : newParent.material_path) || nodeId || '/'`。
6. 在單一 Transaction 中更新自己與所有子孫節點：
```sql
UPDATE nodes
SET parent_id = CASE WHEN id = :nodeId THEN :newParentId ELSE parent_id END,
    material_path = :newPrefix || substr(material_path, length(:oldPrefix) + 1),
    updated_at = :now
WHERE material_path LIKE :oldPrefix || '%';
```
7. 呼叫 `syncSubtreeFts(nodeId)` 更新受影響物品的 `location_path`。

### 4.2 軟刪除與整批還原（`delete_batch_id`）
- **刪除含物品容器時**，UI 先讓使用者選擇「內容一併移至最近刪除」或「先搬到其他位置」。
- 一併刪除時，產生唯一 `batchId = uuid()`，於單一 Transaction 內將該子樹所有 `nodes`、`items`、`item_lots`、`media`、`identifiers` 同時標記 `deleted_at = :now`、`delete_batch_id = :batchId`。
- **還原時**，依相同 `delete_batch_id` 一次還原全部關聯紀錄，並重建受影響物品的 FTS 索引。

### 4.3 30 天過期軟刪除硬清理（Purge Job）
1. 先查詢 `deleted_at < :now - 30days` 的 `media` 實體路徑清單（**此時先不刪檔案**）。
2. 在單一 Transaction 中依序硬刪除：`items_fts` → `media` → `item_tags` → `identifiers` → `item_lots` → `items` → `nodes`（先子後父）。
3. Commit 成功後，逐一刪除無其他紀錄引用的硬碟實體檔案（失敗者由「掃描孤兒檔案」補清）。

---

## 5. Phase 4 擴充：家庭共用與同步欄位

啟用家庭共用（Supabase PostgreSQL）時，透過 Drift Migration 新增下列欄位與表格：

### 5.1 同步表需新增的 5 個欄位
針對 `nodes`、`items`、`item_lots`、`media`、`tags`、`item_tags`、`barcode_cache`：
- `household_id TEXT NOT NULL`（將 `uq_tags_name_active` 與 `barcode_cache` 主鍵改為與 `household_id` 複合唯一）
- `updated_by TEXT`
- `sync_status TEXT NOT NULL DEFAULT 'SYNCED'`（`'SYNCED' | 'PENDING_UPLOAD' | 'CONFLICT'`）
- `server_version INTEGER NOT NULL DEFAULT 0`
- `field_versions_json TEXT`（伺服器指派之欄位級版本號，不依賴裝置時鐘）

### 5.2 新增家庭與 Outbox 資料表
```sql
CREATE TABLE households (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  invite_code TEXT UNIQUE,
  invite_expires_at INTEGER,
  created_by TEXT NOT NULL,
  created_at INTEGER NOT NULL
);

CREATE TABLE household_members (
  household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL,
  display_name TEXT NOT NULL,
  role TEXT NOT NULL CHECK (role IN ('OWNER', 'EDITOR', 'VIEWER')),
  joined_at INTEGER NOT NULL,
  PRIMARY KEY (household_id, user_id)
);

CREATE TABLE sync_outbox (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  op_id TEXT NOT NULL UNIQUE,            -- 冪等鍵 UUID，伺服器拒絕對同 op_id 重複套用
  entity_type TEXT NOT NULL CHECK (
    entity_type IN ('NODE', 'ITEM', 'LOT', 'LOT_QTY_DELTA', 'MEDIA', 'TAG', 'ITEM_TAG', 'BARCODE')
  ),
  entity_id TEXT NOT NULL,
  operation TEXT NOT NULL CHECK (operation IN ('UPSERT', 'DELETE', 'DELTA')),
  payload_json TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  retry_count INTEGER NOT NULL DEFAULT 0
);
```

### 5.3 單機轉家庭遷移程序
1. 取得新 `household_id`。
2. 單一 Transaction 內補填所有本地資料的 `household_id` 與 `sync_status = 'PENDING_UPLOAD'`。
3. 依相依順序（`nodes` → `items` → `item_lots` → `tags` → `item_tags` → `media`）寫入 `sync_outbox`（每筆配發新 `op_id`）。
4. 背景執行上傳，成功後更新 `sync_status = 'SYNCED'` 並刪除對應 outbox 列。

---

## 6. Schema Migration 規範

- 每次變更表結構必須遞增 Drift 的 `schemaVersion`（`v1 → v2 → ...`）。
- 嚴禁在正式程式碼使用 `fallbackToDestructiveMigration` 或刪庫重建。
- 每次新增 Migration 必須附帶對應的 **Migration Test**（匯入舊版 fixture DB → 執行升級 → 驗證資料筆數、約束與 FTS5 可正常查詢）。

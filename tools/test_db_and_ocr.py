import re
import sqlite3
import unittest
import uuid
from dataclasses import dataclass
from datetime import date
from enum import Enum
from typing import Optional

DDL = """
PRAGMA foreign_keys = ON;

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
  actor_id TEXT,
  created_at INTEGER NOT NULL
);
CREATE INDEX idx_logs_item_time ON inventory_logs(item_id, created_at DESC);

CREATE TABLE media (
  id TEXT PRIMARY KEY NOT NULL,
  item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
  file_path TEXT NOT NULL,
  thumb_path TEXT,
  original_path TEXT,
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

CREATE TABLE barcode_cache (
  barcode TEXT PRIMARY KEY NOT NULL,
  product_name TEXT NOT NULL,
  brand TEXT,
  default_category TEXT,
  source TEXT NOT NULL CHECK (source IN ('USER', 'OPEN_FOOD_FACTS', 'OPEN_LIBRARY', 'GOOGLE_BOOKS')),
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);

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

CREATE TABLE saved_filters (
  id TEXT PRIMARY KEY NOT NULL,
  name TEXT NOT NULL,
  filter_json TEXT NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);

CREATE VIRTUAL TABLE items_fts USING fts5(
  item_id UNINDEXED,
  name,
  notes,
  tag_names,
  location_path,
  tokenize = 'trigram'
);

CREATE TRIGGER trg_items_after_soft_delete
AFTER UPDATE OF deleted_at ON items
WHEN NEW.deleted_at IS NOT NULL AND OLD.deleted_at IS NULL
BEGIN
  DELETE FROM items_fts WHERE item_id = NEW.id;
END;
"""

REBUILD_FTS_SQL = """
DELETE FROM items_fts;
WITH RECURSIVE node_breadcrumb(id, full_path) AS (
  SELECT id, name FROM nodes WHERE parent_id IS NULL AND deleted_at IS NULL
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
"""


class InvalidMoveException(Exception):
    pass


def move_node(conn: sqlite3.Connection, node_id: str, new_parent_id: Optional[str], now: int = 1000):
    row = conn.execute(
        "SELECT id, node_type, material_path FROM nodes WHERE id = ? AND deleted_at IS NULL",
        (node_id,),
    ).fetchone()
    if not row:
        raise InvalidMoveException("Node not found")
    _, node_type, old_prefix = row
    if node_type == "SPACE" and new_parent_id is not None:
        raise InvalidMoveException("SPACE cannot be moved inside another node")
    if node_id == new_parent_id:
        raise InvalidMoveException("Cannot move node into itself")

    if new_parent_id is None:
        new_prefix = f"/{node_id}/"
    else:
        parent = conn.execute(
            "SELECT material_path FROM nodes WHERE id = ? AND deleted_at IS NULL",
            (new_parent_id,),
        ).fetchone()
        if not parent:
            raise InvalidMoveException("Target parent not found")
        parent_path = parent[0]
        if f"/{node_id}/" in parent_path:
            raise InvalidMoveException("Cannot move node into its own descendant")
        new_prefix = f"{parent_path}{node_id}/"

    with conn:
        conn.execute(
            """
            UPDATE nodes
            SET parent_id = CASE WHEN id = ? THEN ? ELSE parent_id END,
                material_path = ? || substr(material_path, length(?) + 1),
                updated_at = ?
            WHERE material_path LIKE ? || '%'
            """,
            (node_id, new_parent_id, new_prefix, old_prefix, now, old_prefix),
        )
        conn.executescript(REBUILD_FTS_SQL)


def search_items(conn: sqlite3.Connection, q: str):
    q = q.strip()
    if not q:
        return []
    if len(q) >= 3:
        escaped = '"' + q.replace('"', '""') + '"'
        return conn.execute(
            """
            SELECT i.id, i.name, f.location_path
            FROM items_fts f
            JOIN items i ON i.id = f.item_id
            WHERE items_fts MATCH ? AND i.deleted_at IS NULL
            LIMIT 100
            """,
            (escaped,),
        ).fetchall()
    return conn.execute(
        """
        SELECT DISTINCT i.id, i.name, n.name
        FROM items i
        LEFT JOIN item_tags it ON it.item_id = i.id AND it.deleted_at IS NULL
        LEFT JOIN tags t ON t.id = it.tag_id AND t.deleted_at IS NULL
        JOIN nodes n ON n.id = i.node_id AND n.deleted_at IS NULL
        WHERE i.deleted_at IS NULL
          AND (
            i.name LIKE '%' || ? || '%'
            OR COALESCE(i.notes, '') LIKE '%' || ? || '%'
            OR COALESCE(t.name, '') LIKE '%' || ? || '%'
            OR n.name LIKE '%' || ? || '%'
          )
        LIMIT 100
        """,
        (q, q, q, q),
    ).fetchall()


class OcrConfidence(Enum):
    HIGH = "HIGH"
    MEDIUM = "MEDIUM"
    LOW = "LOW"


@dataclass
class ParsedExpiryResult:
    expiry_date: Optional[str]
    confidence: OcrConfidence
    needs_confirm: bool = True
    matched_keyword: Optional[str] = None


EXP_KEYWORDS = ["有效期限", "有效日期", "賞味期限", "保存期限至", "BEST BEFORE", "USE BY", "BBE", "EXP"]
EXCLUDE_KEYWORDS = ["製造日期", "生產日期", "MFG", "MFD", "批號", "LOT"]

FULLWIDTH_MAP = str.maketrans("０１２３４５６７８９／－．：", "0123456789/-.:")


def _safe_date(y: int, m: int, d: int) -> Optional[date]:
    try:
        return date(y, m, d)
    except ValueError:
        return None


def _add_months(d: date, months: int) -> date:
    m = d.month - 1 + months
    y = d.year + m // 12
    m = m % 12 + 1
    day = min(d.day, [31, 29 if (y % 4 == 0 and (y % 100 != 0 or y % 400 == 0)) else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1])
    return date(y, m, day)


def _extract_dates_with_pos(text: str):
    results = []
    # Pattern: YYYY.MM.DD / YYY.MM.DD / YY.MM.DD / YYYY年MM月DD日 / YYYYMMDD
    pat = re.compile(r"(?:民國\s*)?(\d{2,4})[./\-年](\d{1,2})[./\-月](\d{1,2})日?|(\d{4})(\d{2})(\d{2})")
    for m in pat.finditer(text):
        if m.group(1):
            raw_y, raw_m, raw_d = int(m.group(1)), int(m.group(2)), int(m.group(3))
        else:
            raw_y, raw_m, raw_d = int(m.group(4)), int(m.group(5)), int(m.group(6))
        if 100 <= raw_y <= 199:
            y = raw_y + 1911
        elif 2500 <= raw_y <= 2699:
            y = raw_y - 543
        elif raw_y < 100:
            y = 2000 + raw_y
        elif 2000 <= raw_y <= 2099:
            y = raw_y
        else:
            continue
        dt = _safe_date(y, raw_m, raw_d)
        if dt:
            results.append((m.start(), m.end(), dt))
    return results


def parse_expiry(raw_text: str) -> ParsedExpiryResult:
    norm = raw_text.translate(FULLWIDTH_MAP).upper()
    dates = _extract_dates_with_pos(norm)
    if not dates:
        return ParsedExpiryResult(None, OcrConfidence.LOW, needs_confirm=True)

    exp_candidates = []
    mfg_dates = []
    unknown_candidates = []

    for start, _, dt in dates:
        window = norm[max(0, start - 14) : start]
        best_exp = max(((window.rfind(k), k) for k in EXP_KEYWORDS if k in window), default=(-1, None))
        best_exc = max(((window.rfind(k), k) for k in EXCLUDE_KEYWORDS if k in window), default=(-1, None))
        if best_exp[0] > best_exc[0]:
            exp_candidates.append((dt, best_exp[1]))
        elif best_exc[0] > best_exp[0]:
            if any(k in window for k in ["製造日期", "生產日期", "MFG", "MFD"]):
                mfg_dates.append(dt)
        else:
            unknown_candidates.append(dt)

    if exp_candidates:
        dt, kw = max(exp_candidates, key=lambda x: x[0])
        return ParsedExpiryResult(dt.isoformat(), OcrConfidence.HIGH, needs_confirm=True, matched_keyword=kw)

    if mfg_dates and not unknown_candidates:
        shelf_m = re.search(r"保存期限\s*(\d+)\s*個?月", norm)
        if shelf_m:
            est = _add_months(mfg_dates[0], int(shelf_m.group(1)))
            return ParsedExpiryResult(est.isoformat(), OcrConfidence.LOW, needs_confirm=True, matched_keyword="保存期限推算")
        return ParsedExpiryResult(None, OcrConfidence.LOW, needs_confirm=True, matched_keyword="MFG_ONLY")

    if len(unknown_candidates) == 1:
        return ParsedExpiryResult(unknown_candidates[0].isoformat(), OcrConfidence.MEDIUM, needs_confirm=True)
    if len(unknown_candidates) > 1:
        return ParsedExpiryResult(max(unknown_candidates).isoformat(), OcrConfidence.LOW, needs_confirm=True)
    return ParsedExpiryResult(None, OcrConfidence.LOW, needs_confirm=True)


class TestDatabaseAndOcr(unittest.TestCase):
    def setUp(self):
        self.conn = sqlite3.connect(":memory:")
        self.conn.executescript(DDL)

    def tearDown(self):
        self.conn.close()

    def _add_node(self, nid, name, ntype, parent_id=None, path=None):
        path = path or (f"/{nid}/" if parent_id is None else f"/{parent_id}/{nid}/")
        self.conn.execute(
            "INSERT INTO nodes (id, parent_id, name, node_type, template_type, material_path, updated_at) VALUES (?,?,?,?,?,?,?)",
            (nid, parent_id, name, ntype, "CUSTOM", path, 1),
        )

    def _add_item(self, iid, node_id, name, barcode=None):
        self.conn.execute(
            "INSERT INTO items (id, node_id, name, barcode, updated_at) VALUES (?,?,?,?,?)",
            (iid, node_id, name, barcode, 1),
        )

    def test_tc_db_01_move_subtree_and_fts(self):
        self._add_node("A", "房間A", "SPACE", None, "/A/")
        self._add_node("C", "房間C", "SPACE", None, "/C/")
        self._add_node("B", "箱子B", "CONTAINER", "A", "/A/B/")
        self._add_node("D", "內盒D", "CONTAINER", "B", "/A/B/D/")
        self._add_item("I1", "D", "冬季毛衣外套")
        self.conn.executescript(REBUILD_FTS_SQL)

        move_node(self.conn, "B", "C")
        d_path = self.conn.execute("SELECT material_path FROM nodes WHERE id='D'").fetchone()[0]
        self.assertEqual(d_path, "/C/B/D/")
        fts_loc = self.conn.execute("SELECT location_path FROM items_fts WHERE item_id='I1'").fetchone()[0]
        self.assertEqual(fts_loc, "房間C / 箱子B / 內盒D")

    def test_tc_db_02_prevent_cycle_and_space_nesting(self):
        self._add_node("A", "廚房", "SPACE", None, "/A/")
        self._add_node("S2", "臥室", "SPACE", None, "/S2/")
        self._add_node("B", "抽屜", "CONTAINER", "A", "/A/B/")
        with self.assertRaises(InvalidMoveException):
            move_node(self.conn, "A", "A")
        with self.assertRaises(InvalidMoveException):
            move_node(self.conn, "A", "B")
        with self.assertRaises(InvalidMoveException):
            move_node(self.conn, "S2", "A")

    def test_tc_db_03_batch_soft_delete_and_restore(self):
        self._add_node("A", "儲藏室", "SPACE", None, "/A/")
        self._add_node("B", "搬家箱1", "CONTAINER", "A", "/A/B/")
        self._add_item("I1", "B", "延長線")
        batch = str(uuid.uuid4())
        with self.conn:
            self.conn.execute("UPDATE nodes SET deleted_at=100, delete_batch_id=? WHERE id='B'", (batch,))
            self.conn.execute("UPDATE items SET deleted_at=100, delete_batch_id=? WHERE id='I1'", (batch,))
        self.assertEqual(self.conn.execute("SELECT COUNT(*) FROM items_fts WHERE item_id='I1'").fetchone()[0], 0)
        with self.conn:
            self.conn.execute("UPDATE nodes SET deleted_at=NULL, delete_batch_id=NULL WHERE delete_batch_id=?", (batch,))
            self.conn.execute("UPDATE items SET deleted_at=NULL, delete_batch_id=NULL WHERE delete_batch_id=?", (batch,))
            self.conn.executescript(REBUILD_FTS_SQL)
        self.assertEqual(self.conn.execute("SELECT COUNT(*) FROM items_fts WHERE item_id='I1'").fetchone()[0], 1)

    def test_tc_fts_01_02_03_chinese_search_and_rebuild(self):
        self._add_node("A", "書房", "SPACE", None, "/A/")
        self._add_item("I1", "A", "中華民國護照")
        self.conn.executescript(REBUILD_FTS_SQL)
        # 2-char Chinese via LIKE
        self.assertEqual(len(search_items(self.conn, "護照")), 1)
        # 4-char Chinese via FTS5 trigram
        self.assertEqual(len(search_items(self.conn, "民國護照")), 1)
        # Rename node & rebuild
        self.conn.execute("UPDATE nodes SET name='主臥書桌' WHERE id='A'")
        self.conn.executescript(REBUILD_FTS_SQL)
        self.assertEqual(len(search_items(self.conn, "主臥書桌")), 1)
        self.assertEqual(len(search_items(self.conn, "書房")), 0)

    def test_tc_lot_01_multi_expiry_lots_and_non_negative(self):
        self._add_node("F", "冰箱", "SPACE", None, "/F/")
        self._add_item("M", "F", "鮮奶")
        self.conn.execute("INSERT INTO item_lots (id, item_id, quantity, expiry_date, updated_at) VALUES ('L1','M',1,'2026-12-26',1)")
        self.conn.execute("INSERT INTO item_lots (id, item_id, quantity, expiry_date, updated_at) VALUES ('L2','M',2,'2027-01-02',1)")
        # Consume L1 only
        self.conn.execute("UPDATE item_lots SET quantity=0 WHERE id='L1'")
        total = self.conn.execute("SELECT SUM(quantity) FROM item_lots WHERE item_id='M' AND deleted_at IS NULL").fetchone()[0]
        self.assertEqual(total, 2.0)
        with self.assertRaises(sqlite3.IntegrityError):
            self.conn.execute("UPDATE item_lots SET quantity=-1 WHERE id='L2'")

    def test_tc_bar_03_duplicate_barcode_allowed(self):
        self._add_node("F", "冰箱", "SPACE", None, "/F/")
        self._add_item("I1", "F", "綠茶 A", barcode="4710001234567")
        self._add_item("I2", "F", "綠茶 B", barcode="4710001234567")
        rows = self.conn.execute("SELECT id FROM items WHERE barcode='4710001234567'").fetchall()
        self.assertEqual(len(rows), 2)

    def test_tc_ocr_01_to_08(self):
        r1 = parse_expiry("有效日期 115.12.01")
        self.assertEqual((r1.expiry_date, r1.confidence, r1.needs_confirm), ("2026-12-01", OcrConfidence.HIGH, True))
        self.assertEqual(parse_expiry("EXP 2569/05/20").expiry_date, "2026-05-20")
        self.assertEqual(parse_expiry("MFG 2026.01.10 EXP 2027.01.09").expiry_date, "2027-01-09")
        self.assertEqual(parse_expiry("2024.02.29").expiry_date, "2024-02-29")
        self.assertIsNone(parse_expiry("2026.02.29").expiry_date)
        self.assertEqual((parse_expiry("26.08.15").expiry_date, parse_expiry("26.08.15").confidence), ("2026-08-15", OcrConfidence.MEDIUM))
        self.assertIsNone(parse_expiry("賞味期限 2026.12").expiry_date)
        self.assertEqual(parse_expiry("MFG 2026.12.01 EXP 2027.12.01 LOT 2028.01.01").expiry_date, "2027-12-01")
        r8 = parse_expiry("製造日期 2026.01.10 保存期限 18 個月")
        self.assertEqual((r8.expiry_date, r8.confidence), ("2027-07-10", OcrConfidence.LOW))


if __name__ == "__main__":
    unittest.main(verbosity=2)

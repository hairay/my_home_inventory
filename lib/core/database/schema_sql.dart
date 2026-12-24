/// Splits [ddl] into individual SQL statements.
///
/// Lines are accumulated until one ends with `;`. As the single exception, a
/// statement starting with `CREATE TRIGGER` embeds its own `BEGIN ... END;`
/// block (with inner `;` terminators), so it only ends on a standalone
/// `END;` line.
///
/// Pure string processing: both whitespace and line breaks between statements
/// are normalised away, and every returned statement is non-empty and ends
/// with `;`.
///
/// Known limitations — the splitter is intentionally a thin tool for the
/// verified DDL in [SchemaSql.createTablesV1] and does NOT support:
/// * `;` appearing inside a string literal (it would terminate the statement);
/// * trailing `--` comments ending with `;` (the comment line is treated as a
///   statement terminator);
/// * `/* */` block comments spanning lines (their `;` would split wrongly);
/// * single-line triggers such as `CREATE TRIGGER ... BEGIN ... END;` (the
///   trigger detection is line-based and requires `END;` on its own line).
List<String> splitSqlStatements(String ddl) {
  final statements = <String>[];
  final buffer = StringBuffer();
  var insideTrigger = false;

  for (final line in ddl.split('\n')) {
    final trimmed = line.trim();
    if (buffer.isEmpty && trimmed.isEmpty) continue;

    if (buffer.isNotEmpty) buffer.write('\n');
    buffer.write(trimmed);

    final upper = trimmed.toUpperCase();
    if (!insideTrigger && upper.startsWith('CREATE TRIGGER')) {
      insideTrigger = true;
    }
    if (!trimmed.endsWith(';')) continue;
    if (insideTrigger && upper != 'END;') continue;

    statements.add(buffer.toString());
    buffer.clear();
    insideTrigger = false;
  }
  return statements;
}

/// Verified SQLite >= 3.34 DDL, FTS5 trigram setup, and rebuild SQL.
/// Verified against SQLite 3.40.1 via tools/test_db_and_ocr.py.
class SchemaSql {
  /// Individual DDL statements of [createTablesV1], in file order:
  /// 10 CREATE TABLE + 14 CREATE INDEX + 1 CREATE VIRTUAL TABLE (FTS5)
  /// + 1 CREATE TRIGGER.
  ///
  /// Cached: the DDL is a compile-time constant, so the split result is
  /// computed once and reused by every database opening.
  static final List<String> createStatementsV1 = splitSqlStatements(
    createTablesV1,
  );

  static const List<String> pragmas = [
    'PRAGMA foreign_keys = ON;',
    'PRAGMA journal_mode = WAL;',
    'PRAGMA synchronous = NORMAL;',
    'PRAGMA busy_timeout = 5000;',
  ];

  static const String createTablesV1 = r'''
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
''';

  static const String rebuildItemsFts = r'''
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
''';
}

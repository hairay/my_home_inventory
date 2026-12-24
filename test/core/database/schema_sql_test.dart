import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/schema_sql.dart';

/// Normalises a SQL string for comparison by removing all whitespace.
String _normalize(String sql) => sql.replaceAll(RegExp(r'\s+'), '');

void main() {
  group('splitSqlStatements(createTablesV1)', () {
    final statements = splitSqlStatements(SchemaSql.createTablesV1);

    test('產生 26 個語句（10 表 + 14 索引 + 1 FTS5 虛擬表 + 1 trigger）', () {
      expect(statements, hasLength(26));

      int countOf(String keyword) => statements
          .where((statement) => statement.toUpperCase().startsWith(keyword))
          .length;

      expect(countOf('CREATE TABLE'), 10);
      // 12 plain + 2 unique indexes (uq_identifiers_active, uq_tags_name_active).
      expect(countOf('CREATE INDEX'), 12);
      expect(countOf('CREATE UNIQUE INDEX'), 2);
      expect(countOf('CREATE INDEX') + countOf('CREATE UNIQUE INDEX'), 14);
      expect(countOf('CREATE VIRTUAL TABLE'), 1);
      expect(countOf('CREATE TRIGGER'), 1);
    });

    test('每個語句皆非空且以分號結尾', () {
      for (final statement in statements) {
        expect(statement.trim(), isNotEmpty);
        expect(statement.trimRight(), endsWith(';'));
      }
    });

    test('接回後僅空白差異，應與原始 DDL 完全相等', () {
      expect(
        _normalize(statements.join('\n')),
        _normalize(SchemaSql.createTablesV1),
      );
    });

    test('trigger 內含分號的 BEGIN...END 區塊不會被切割', () {
      final trigger = statements.singleWhere(
        (statement) => statement.toUpperCase().startsWith('CREATE TRIGGER'),
      );
      expect(
        trigger.toUpperCase(),
        contains('DELETE FROM ITEMS_FTS WHERE ITEM_ID = NEW.ID;'),
      );
      expect(trigger.trimRight(), endsWith('END;'));
    });
  });

  group('SchemaSql.rebuildItemsFts', () {
    test('為單一語句序列（不含 BEGIN/COMMIT），可完整切割且以分號結尾', () {
      final sql = SchemaSql.rebuildItemsFts;
      final statements = splitSqlStatements(sql);

      // Two statements: the DELETE plus the recursive INSERT ... SELECT.
      expect(statements, hasLength(2));
      expect(statements.first.toUpperCase(), startsWith('DELETE FROM'));
      expect(statements.last.toUpperCase(), startsWith('WITH RECURSIVE'));

      for (final statement in statements) {
        expect(statement.trim(), isNotEmpty);
        expect(statement.trimRight(), endsWith(';'));
      }
      expect(_normalize(statements.join('\n')), _normalize(sql));

      // The caller decides the transaction scope, so the snippet itself must
      // not contain BEGIN TRANSACTION / COMMIT.
      expect(sql.toUpperCase(), isNot(contains('BEGIN')));
      expect(sql.toUpperCase(), isNot(contains('COMMIT')));
    });
  });

  group('SchemaSql.createStatementsV1', () {
    test('與直接呼叫 splitSqlStatements(createTablesV1) 等價', () {
      expect(
        SchemaSql.createStatementsV1,
        splitSqlStatements(SchemaSql.createTablesV1),
      );
    });
  });
}

import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/fts/search_query_router.dart';

void main() {
  group('routeFor：查詢長度與路由決策', () {
    test('長度 0（空字串）→ none', () {
      expect(routeFor(''), SearchRoute.none);
    });

    test('長度 0（純空白）→ none', () {
      expect(routeFor('   '), SearchRoute.none);
      expect(routeFor(' \t '), SearchRoute.none);
    });

    test('長度 1 → like', () {
      expect(routeFor('護'), SearchRoute.like);
      expect(routeFor('x'), SearchRoute.like);
    });

    test('長度 2 → like', () {
      expect(routeFor('護照'), SearchRoute.like);
      expect(routeFor('電池'), SearchRoute.like);
    });

    test('長度 3 → ftsTrigram', () {
      expect(routeFor('護照件'), SearchRoute.ftsTrigram);
      expect(routeFor('passport'), SearchRoute.ftsTrigram);
    });

    test('前後空白先 trim 再計算長度', () {
      expect(routeFor(' 護照 '), SearchRoute.like);
      expect(routeFor('\u3000護照\u3000'), SearchRoute.like);
      expect(routeFor('  護照件  '), SearchRoute.ftsTrigram);
    });

    test('CJK 以 runes 計數而非 UTF-16 code units', () {
      // '主臥書桌' = 4 runes（6 個 UTF-16 code units），仍走 FTS。
      expect(routeFor('主臥書桌'), SearchRoute.ftsTrigram);
      // 補充符文字（代理對）以 runes 計數：2 個 emoji = 2 runes → like。
      expect(routeFor('😀😀'), SearchRoute.like);
      expect(routeFor('😀😀😀'), SearchRoute.ftsTrigram);
    });
  });

  group('escapeFtsPhrase：雙引號包覆與複寫', () {
    test('一般查詢以雙引號包覆', () {
      expect(escapeFtsPhrase('主臥書桌'), '"主臥書桌"');
      expect(escapeFtsPhrase('NEAR'), '"NEAR"');
    });

    test('內部雙引號複寫為兩個雙引號', () {
      expect(escapeFtsPhrase('護"照'), '"護""照"');
      expect(escapeFtsPhrase('a"b"c'), '"a""b""c"');
      expect(escapeFtsPhrase('"'), '""""');
    });
  });

  group('escapeLikePattern：跳脫 LIKE 萬用字元', () {
    test('一般中英數不變', () {
      expect(escapeLikePattern('電池'), '電池');
      expect(escapeLikePattern('passport 123'), 'passport 123');
    });

    test('底線跳脫為 \\_', () {
      expect(escapeLikePattern('my_table'), r'my\_table');
    });

    test('百分比跳脫為 \\%', () {
      expect(escapeLikePattern('100%'), r'100\%');
    });

    test('反斜線先跳脫為 \\\\，避免二次解讀', () {
      expect(escapeLikePattern(r'a\b'), r'a\\b');
    });

    test('混合萬用字元全部跳脫', () {
      expect(escapeLikePattern(r'%_\'), r'\%\_\\');
    });
  });
}

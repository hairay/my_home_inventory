import 'package:flutter_test/flutter_test.dart';

import '../../tools/coverage_report.dart' as coverage;

void main() {
  group('parseLcov', () {
    test('解析 SF/LF/LH 與 end_of_record 成檔案清單', () {
      const String lcov = '''
SF:lib/app/app.dart
DA:1,1
LF:10
LH:8
end_of_record
SF:lib/core/model/view_mode.dart
LF:4
LH:4
end_of_record
''';

      final List<coverage.FileCoverage> files = coverage.parseLcov(lcov);

      expect(files, hasLength(2));
      expect(files[0].path, equals('lib/app/app.dart'));
      expect(files[0].linesFound, equals(10));
      expect(files[0].linesHit, equals(8));
      expect(files[0].ratio, closeTo(0.8, 1e-9));
      expect(files[1].path, equals('lib/core/model/view_mode.dart'));
      expect(files[1].linesFound, equals(4));
      expect(files[1].linesHit, equals(4));
      expect(files[1].ratio, equals(1.0));
    });

    test('容忍 CRLF、縮排與缺少 end_of_record 的尾端區塊', () {
      const String lcov =
          'TN:test\r\nSF:lib/a.dart\r\nLF:5\r\nLH:2\r\n'
          'end_of_record\r\nSF:lib/b.dart\nLF:6\nLH:6\n';

      final List<coverage.FileCoverage> files = coverage.parseLcov(lcov);

      expect(files, hasLength(2));
      expect(files[1].path, equals('lib/b.dart'));
      expect(files[1].linesFound, equals(6));
      expect(files[1].linesHit, equals(6));
    });

    test('空的或無記錄內容回傳空清單', () {
      expect(coverage.parseLcov(''), isEmpty);
      expect(coverage.parseLcov('TN:prefix\n'), isEmpty);
    });

    test('Windows 反斜線路徑正規化為正斜線', () {
      const String lcov =
          'SF:lib\\core\\database\\app_database.g.dart\n'
          'LF:100\nLH:10\nend_of_record\n'
          'SF:lib\\app\\app.dart\nLF:5\nLH:5\nend_of_record\n';

      final List<coverage.FileCoverage> files = coverage.parseLcov(lcov);

      expect(files[0].path, equals('lib/core/database/app_database.g.dart'));
      expect(files[1].path, equals('lib/app/app.dart'));
      // 正規化後生成碼／資料表排除與目錄分組皆正確作用。
      expect(coverage.isGeneratedCode(files[0].path), isTrue);
      expect(coverage.isGeneratedCode(files[1].path), isFalse);
      expect(coverage.topLevelDirectory(files[1].path), equals('lib/app'));
    });

    test('LF/LH 為非數字時略過該區塊（不拋例外）', () {
      const String lcov =
          'SF:lib/a.dart\nLF:nan\nLH:1\nend_of_record\n'
          'SF:lib/b.dart\nLF:4\nLH:1\nend_of_record\n';

      final List<coverage.FileCoverage> files = coverage.parseLcov(lcov);

      expect(files, hasLength(1));
      expect(files.single.path, equals('lib/b.dart'));
    });
  });

  group('isGeneratedCode', () {
    test('排除 *.g.dart 與 lib/core/database/tables/', () {
      expect(
        coverage.isGeneratedCode('lib/core/database/app_database.g.dart'),
        isTrue,
      );
      expect(
        coverage.isGeneratedCode('lib/core/database/tables/nodes.dart'),
        isTrue,
      );
      expect(
        coverage.isGeneratedCode('lib/core/database/app_database.dart'),
        isFalse,
      );
      expect(coverage.isGeneratedCode('lib/app/app.dart'), isFalse);
      expect(
        coverage.isGeneratedCode('lib/app/widgets/placeholder_page.dart'),
        isFalse,
      );
    });
  });

  group('topLevelDirectory', () {
    test('lib/app 整體一組，core/features 依子目錄分組', () {
      expect(coverage.topLevelDirectory('lib/app/app.dart'), equals('lib/app'));
      expect(
        coverage.topLevelDirectory('lib/app/shell/app_shell.dart'),
        equals('lib/app'),
      );
      expect(
        coverage.topLevelDirectory('lib/core/database/app_database.dart'),
        equals('lib/core/database'),
      );
      expect(
        coverage.topLevelDirectory('lib/core/model/view_mode.dart'),
        equals('lib/core/model'),
      );
      expect(
        coverage.topLevelDirectory(
          'lib/features/items/data/drift_item_repository.dart',
        ),
        equals('lib/features/items'),
      );
      expect(
        coverage.topLevelDirectory('lib/core/constants.dart'),
        equals('lib/core'),
      );
    });
  });

  group('buildReport', () {
    /// 一個固定的小樣本：生成碼攤平前後差異明顯，且含低覆蓋檔。
    final List<coverage.FileCoverage> sample = <coverage.FileCoverage>[
      const coverage.FileCoverage(
        path: 'lib/core/database/app_database.g.dart',
        linesFound: 900,
        linesHit: 90,
      ),
      const coverage.FileCoverage(
        path: 'lib/core/database/tables/nodes.dart',
        linesFound: 100,
        linesHit: 10,
      ),
      const coverage.FileCoverage(
        path: 'lib/app/app.dart',
        linesFound: 10,
        linesHit: 9,
      ),
      const coverage.FileCoverage(
        path: 'lib/core/model/view_mode.dart',
        linesFound: 4,
        linesHit: 4,
      ),
      const coverage.FileCoverage(
        path: 'lib/features/items/data/drift_item_repository.dart',
        linesFound: 50,
        linesHit: 20,
      ),
    ];

    test('整體覆蓋同時給出含與排除生成碼兩種數字', () {
      final String report = coverage.buildReport(sample);

      // 含生成碼：(90+10+9+4+20) / (900+100+10+4+50) = 133/1064 ≈ 12.50%。
      expect(report, contains('整體行覆蓋（含生成碼）: 12.50% (133/1064, 5 檔)'));
      // 排除生成碼：(9+4+20) / (10+4+50) = 33/64 ≈ 51.56%。
      expect(
        report,
        contains(
          '整體行覆蓋（排除 *.g.dart 與 lib/core/database/tables/）: 51.56% (33/64, 3 檔)',
        ),
      );
    });

    test('各頂層目錄覆蓋率只計手寫檔', () {
      final String report = coverage.buildReport(sample);

      // 目錄區段：lib/app: 9/10；lib/core/model: 4/4；
      // lib/features/items: 20/50。lib/core/database 僅剩 tables
      // （全排除）→ 不應出現於目錄區段。
      final int directoryStart = report.indexOf('各頂層目錄');
      final int lowStart = report.indexOf('覆蓋率低於');
      final String directorySection = report.substring(
        directoryStart,
        lowStart,
      );
      expect(directorySection, contains('lib/app'));
      expect(directorySection, contains('lib/core/model'));
      expect(directorySection, contains('lib/features/items'));
      expect(directorySection, isNot(contains('lib/core/database')));
    });

    test('列出低於門檻的手寫檔並由低至高排序', () {
      final String report = coverage.buildReport(
        sample,
        lowCoverageThreshold: 0.8,
      );

      // 樣本中低於 80% 的手寫檔：drift_item_repository（40%）。
      final String lowSection = report.substring(report.indexOf('覆蓋率低於'));
      expect(
        lowSection,
        contains('lib/features/items/data/drift_item_repository.dart'),
      );
      expect(lowSection, contains('40.00% (20/50)'));
      // 達標檔（lib/app/app.dart 90%、view_mode 100%）不在清單。
      expect(lowSection, isNot(contains('lib/app/app.dart')));
      expect(lowSection, isNot(contains('view_mode.dart')));
    });

    test('全數達標時列「（無）」', () {
      const List<coverage.FileCoverage> allGood = <coverage.FileCoverage>[
        coverage.FileCoverage(
          path: 'lib/app/app.dart',
          linesFound: 10,
          linesHit: 10,
        ),
      ];

      final String report = coverage.buildReport(allGood);

      expect(report, contains('覆蓋率低於 80.00% 的手寫檔:'));
      expect(report, contains('（無）'));
    });
  });
}

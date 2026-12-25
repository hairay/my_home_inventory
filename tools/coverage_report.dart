/// 覆蓋率報告工具：讀取 `coverage/lcov.info`，排除生成程式碼
/// （`*.g.dart`）與 Drift 資料表宣告（`lib/core/database/tables/`），
/// 輸出整體行覆蓋（含／排除生成碼）、各頂層目錄覆蓋率，以及覆蓋率
/// 低於門檻的手寫檔清單。
///
/// 執行方式：`dart run tools/coverage_report.dart`（需先
/// `flutter test --coverage` 產生 `coverage/lcov.info`）。
library;

import 'dart:io';

/// 行覆蓋低於此比例的手寫檔會被列出。
const double kLowCoverageThreshold = 0.80;

/// 單一檔案的行覆蓋統計。
final class FileCoverage {
  const FileCoverage({
    required this.path,
    required this.linesFound,
    required this.linesHit,
  });

  /// lcov `SF:` 記錄的來源檔路徑。
  final String path;

  /// lcov `LF:`（lines found）。
  final int linesFound;

  /// lcov `LH:`（lines hit）。
  final int linesHit;

  /// 行覆蓋比例；無可計行時視為 100%（沒有可執行陳述式的檔案）。
  double get ratio =>
      linesFound == 0 ? 1.0 : (linesHit / linesFound).clamp(0.0, 1.0);
}

/// 目錄（或整體）的行覆蓋統計。
final class AggregateCoverage {
  AggregateCoverage(this.label, List<FileCoverage> files)
    : linesFound = files.fold(0, (sum, f) => sum + f.linesFound),
      linesHit = files.fold(0, (sum, f) => sum + f.linesHit),
      fileCount = files.length;

  final String label;
  final int linesFound;
  final int linesHit;
  final int fileCount;

  double get ratio =>
      linesFound == 0 ? 1.0 : (linesHit / linesFound).clamp(0.0, 1.0);
}

/// 解析 lcov 內容為各檔案覆蓋率；`SF:` 為檔案起點，`LF:`／`LH:` 為該檔
/// 統計，`end_of_record` 結束一筆。路徑統一以 `/` 呈現（Windows 版
/// flutter test 產生的 lcov 使用 `\`），忽略無法解析的區塊。
List<FileCoverage> parseLcov(String content) {
  final List<FileCoverage> result = <FileCoverage>[];
  String? currentPath;
  int? linesFound;
  int? linesHit;

  void flush() {
    // 區域變數以利 null promotion（閉包變數無法提升）。
    final String? path = currentPath;
    final int? found = linesFound;
    final int? hit = linesHit;
    if (path != null && found != null && hit != null) {
      result.add(FileCoverage(path: path, linesFound: found, linesHit: hit));
    }
    currentPath = null;
    linesFound = null;
    linesHit = null;
  }

  for (final String rawLine in content.split(RegExp(r'\r?\n'))) {
    final String line = rawLine.trim();
    if (line.startsWith('SF:')) {
      // 先前區塊若未正常結束（缺 end_of_record）仍予以保留。
      flush();
      currentPath = line.substring(3).replaceAll(r'\', '/');
    } else if (line.startsWith('LF:')) {
      linesFound = int.tryParse(line.substring(3));
    } else if (line.startsWith('LH:')) {
      linesHit = int.tryParse(line.substring(3));
    } else if (line == 'end_of_record') {
      flush();
    }
  }
  flush();
  return result;
}

/// 是否為應排除的生成程式碼：`*.g.dart` 或 Drift 資料表宣告
/// （`lib/core/database/tables/`）。
bool isGeneratedCode(String path) {
  return path.endsWith('.g.dart') || path.contains('lib/core/database/tables/');
}

/// 檔案的頂層目錄標籤：`lib/app` 整體一組；`lib/core/*` 與
/// `lib/features/*` 依子目錄分組（檔案直接位於 `lib/core`／
/// `lib/features` 之下時歸 `lib/core`／`lib/features` 本身）；其餘以前
/// 兩層路徑為組名。
String topLevelDirectory(String path) {
  final List<String> segments = path.split('/');
  if (segments.length < 2 || segments.first != 'lib') {
    return path;
  }
  final String second = segments[1];
  // 檔案位於第三層（如 lib/core/constants.dart）以上才存在子目錄，
  // 第四層起（如 lib/core/database/app_database.dart）以子目錄分組。
  final bool hasSubdirectory = segments.length >= 4;
  if ((second == 'core' || second == 'features') && hasSubdirectory) {
    return 'lib/$second/${segments[2]}';
  }
  return 'lib/$second';
}

/// 產生報告文字（去除尾端換行）。
String buildReport(
  List<FileCoverage> allFiles, {
  double lowCoverageThreshold = kLowCoverageThreshold,
}) {
  final List<FileCoverage> handWritten = allFiles
      .where((f) => !isGeneratedCode(f.path))
      .toList(growable: false);
  final AggregateCoverage totalAll = AggregateCoverage('all', allFiles);
  final AggregateCoverage totalHandWritten = AggregateCoverage(
    'handwritten',
    handWritten,
  );

  final Map<String, List<FileCoverage>> byDirectory =
      <String, List<FileCoverage>>{};
  for (final FileCoverage file in handWritten) {
    byDirectory
        .putIfAbsent(topLevelDirectory(file.path), () => <FileCoverage>[])
        .add(file);
  }
  final List<String> directoryLabels = byDirectory.keys.toList()..sort();

  final StringBuffer report = StringBuffer()
    ..writeln(
      '整體行覆蓋（含生成碼）: ${_percent(totalAll.ratio)} '
      '(${totalAll.linesHit}/${totalAll.linesFound}, ${totalAll.fileCount} 檔)',
    )
    ..writeln(
      '整體行覆蓋（排除 *.g.dart 與 lib/core/database/tables/）: '
      '${_percent(totalHandWritten.ratio)} '
      '(${totalHandWritten.linesHit}/${totalHandWritten.linesFound}, '
      '${totalHandWritten.fileCount} 檔)',
    )
    ..writeln()
    ..writeln('各頂層目錄覆蓋率（排除生成碼）:');
  for (final String label in directoryLabels) {
    final AggregateCoverage directory = AggregateCoverage(
      label,
      byDirectory[label]!,
    );
    report.writeln(
      '  ${label.padRight(32)} ${_percent(directory.ratio).padLeft(8)} '
      '(${directory.linesHit}/${directory.linesFound})',
    );
  }

  report
    ..writeln()
    ..writeln('覆蓋率低於 ${_percent(lowCoverageThreshold)} 的手寫檔:');
  final List<FileCoverage> lowFiles =
      handWritten.where((f) => f.ratio < lowCoverageThreshold).toList()
        ..sort((a, b) => a.ratio.compareTo(b.ratio));
  if (lowFiles.isEmpty) {
    report.writeln('  （無）');
  } else {
    for (final FileCoverage file in lowFiles) {
      report.writeln(
        '  ${file.path.padRight(56)} ${_percent(file.ratio).padLeft(8)} '
        '(${file.linesHit}/${file.linesFound})',
      );
    }
  }
  return report.toString().trimRight();
}

void main(List<String> args) {
  final String coveragePath = args.isNotEmpty
      ? args.first
      : 'coverage/lcov.info';
  final File file = File(coveragePath);
  if (!file.existsSync()) {
    stderr.writeln('找不到 $coveragePath；請先執行 flutter test --coverage。');
    exitCode = 1;
    return;
  }
  final List<FileCoverage> files = parseLcov(file.readAsStringSync());
  if (files.isEmpty) {
    stderr.writeln('$coveragePath 內沒有任何 SF/LF/LH 記錄。');
    exitCode = 1;
    return;
  }
  stdout.writeln(buildReport(files));
}

String _percent(double ratio) => '${(ratio * 100).toStringAsFixed(2)}%';

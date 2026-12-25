import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/features/items/domain/log_action_label.dart';

/// `logActionLabel`：9 種動作的 zh-TW 標籤，未知值回傳原字串。
void main() {
  test('9 種動作對應 zh-TW 標籤', () {
    expect(logActionLabel('CREATE'), '建立');
    expect(logActionLabel('UPDATE'), '更新');
    expect(logActionLabel('MOVE'), '搬移');
    expect(logActionLabel('CONSUME'), '扣減');
    expect(logActionLabel('RESTOCK'), '補貨');
    expect(logActionLabel('ADJUST'), '調整');
    expect(logActionLabel('MERGE'), '合併');
    expect(logActionLabel('SOFT_DELETE'), '刪除');
    expect(logActionLabel('RESTORE'), '還原');
  });

  test('未知值回傳原字串（歷史資料／未來版本不拋例外）', () {
    expect(logActionLabel('UNKNOWN_ACTION'), 'UNKNOWN_ACTION');
    expect(logActionLabel(''), '');
    expect(logActionLabel('create'), 'create'); // 大小寫視為未知。
  });
}

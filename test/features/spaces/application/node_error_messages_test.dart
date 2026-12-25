import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/spaces/application/node_error_messages.dart';

void main() {
  group('nodeActionErrorMessage', () {
    test('InvalidMoveException → 回傳其 message', () {
      const InvalidMoveException error = InvalidMoveException('不可搬入自己');
      expect(nodeActionErrorMessage(error), '不可搬入自己');
    });

    test('EntityNotFoundException → 「項目已不存在，可能已被刪除」', () {
      const EntityNotFoundException error = EntityNotFoundException(
        'Node',
        'x',
      );
      expect(nodeActionErrorMessage(error), '項目已不存在，可能已被刪除');
    });

    test('ArgumentError → 回傳其 message', () {
      final ArgumentError error = ArgumentError.value('', 'name', '節點名稱不得為空白');
      expect(nodeActionErrorMessage(error), '節點名稱不得為空白');
    });

    test('ArgumentError（無 message）→ 通用失敗訊息', () {
      final ArgumentError error = ArgumentError.value(null);
      expect(nodeActionErrorMessage(error), '操作失敗，請再試一次');
    });

    test('其他例外 → 「操作失敗，請再試一次」', () {
      expect(nodeActionErrorMessage(StateError('boom')), '操作失敗，請再試一次');
    });
  });
}

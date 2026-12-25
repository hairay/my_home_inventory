import 'package:material_ui/material_ui.dart';

/// 通用命名對話框：預填 [initialName]、可修改；trim 後空白時顯示錯誤且
/// 不可確認（不關閉對話框）。確認後回傳 trim 過的名稱，取消回傳 null。
///
/// 空間（節點改名、新容器、範本命名）與標籤管理頁共用；位於 core，
/// feature 之間不互相 import presentation。Key 維持 `node_name_*`
/// （歷史相容，既有測試不受影響）。
Future<String?> showNodeNameDialog(
  BuildContext context, {
  required String title,
  required String initialName,
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext dialogContext) =>
        _NodeNameDialog(title: title, initialName: initialName),
  );
}

final class _NodeNameDialog extends StatefulWidget {
  const _NodeNameDialog({required this.title, required this.initialName});

  final String title;
  final String initialName;

  @override
  State<_NodeNameDialog> createState() => _NodeNameDialogState();
}

final class _NodeNameDialogState extends State<_NodeNameDialog> {
  final TextEditingController _controller = TextEditingController();
  static const String _emptyNameError = '名稱不得為空白';
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller.text = widget.initialName;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _confirm() {
    final String trimmed = _controller.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _errorText = _emptyNameError);
      return;
    }
    Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('node_name_dialog'),
      title: Text(widget.title),
      content: TextField(
        key: const Key('node_name_field'),
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(labelText: '名稱', errorText: _errorText),
        onSubmitted: (String _) => _confirm(),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('node_name_cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('node_name_confirm'),
          onPressed: _confirm,
          child: const Text('確定'),
        ),
      ],
    );
  }
}

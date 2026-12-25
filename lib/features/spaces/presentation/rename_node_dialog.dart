import 'package:material_ui/material_ui.dart';

/// 通用節點命名對話框：預填 [initialName]、可修改；trim 後空白時顯示
/// 錯誤且不可確認（不關閉對話框）。確認後回傳 trim 過的名稱，取消回傳
/// null。改名流程與空間範本命名流程共用。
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

/// 改名流程（語意包裝；行為與 [showNodeNameDialog] 相同）。
Future<String?> showRenameNodeDialog(
  BuildContext context, {
  required String initialName,
}) {
  return showNodeNameDialog(context, title: '改名', initialName: initialName);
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

import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/spaces/domain/space_template_data.dart';
import 'package:my_home_inventory/features/spaces/presentation/rename_node_dialog.dart';
import 'package:my_home_inventory/features/spaces/presentation/space_template.dart';

/// 「新增空間」範本選擇流程：4×2 顯示 8 大範本，點選後跳出名稱對話框
/// （預填範本 defaultName）。成功回傳（範本型別、名稱）；取消回傳 null。
Future<(TemplateType, String)?> showSpaceTemplateSheet(BuildContext context) {
  return showModalBottomSheet<(TemplateType, String)>(
    context: context,
    builder: (BuildContext sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              '選擇空間範本',
              style: Theme.of(sheetContext).textTheme.titleMedium,
            ),
          ),
          Flexible(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: GridView.count(
                key: const Key('space_template_sheet'),
                crossAxisCount: 4,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 1.2,
                children: <Widget>[
                  for (final SpaceTemplateData data in kSpaceTemplateData)
                    _TemplateTile(data: data),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

final class _TemplateTile extends StatelessWidget {
  const _TemplateTile({required this.data});

  final SpaceTemplateData data;

  Future<void> _pick(BuildContext tileContext) async {
    final String? name = await showNodeNameDialog(
      tileContext,
      title: '新增${data.label}',
      initialName: data.defaultName,
    );
    if (name == null) {
      // 使用者取消命名 → 留在範本選擇畫面。
      return;
    }
    if (!tileContext.mounted) {
      return;
    }
    Navigator.of(tileContext).pop((data.type, name));
  }

  @override
  Widget build(BuildContext context) {
    final Color color = parseColorHex(data.colorHex);
    return InkWell(
      key: Key('space_template_${data.type.storageValue}'),
      onTap: () => _pick(context),
      borderRadius: BorderRadius.circular(12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(templateIcon(data.type), color: color, size: 24),
          ),
          const SizedBox(height: 6),
          Text(
            data.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}

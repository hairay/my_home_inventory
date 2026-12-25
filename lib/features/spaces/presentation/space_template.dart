import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/spaces/domain/space_template_data.dart';

/// 範本型別 → Material 圖示（呈現層專屬對應；資料定義見
/// `domain/space_template_data.dart`）。
IconData templateIcon(TemplateType type) => switch (type) {
  TemplateType.fridge => Icons.kitchen,
  TemplateType.pantry => Icons.inventory_2,
  TemplateType.bookshelf => Icons.menu_book,
  TemplateType.closet => Icons.checkroom,
  TemplateType.meds => Icons.medical_services,
  TemplateType.movingBox => Icons.all_inbox,
  TemplateType.collection => Icons.collections_bookmark,
  TemplateType.custom => Icons.category,
};

/// 範本型別 → 預設顏色（取自領域層的 `color_hex` 定義）。
Color templateColor(TemplateType type) =>
    parseColorHex(spaceTemplateDataFor(type).colorHex);

/// 嚴格解析 `#RRGGBB` 為不透明 [Color]；格式錯誤時拋出 [ArgumentError]。
///
/// 供**寫入邊界**（repository 建立／更新節點前驗證）與範本常數使用。
Color parseColorHex(String colorHex) {
  if (!isValidColorHex(colorHex)) {
    throw ArgumentError.value(colorHex, 'colorHex', '顏色格式應為 #RRGGBB');
  }
  final int value = int.parse(colorHex.substring(1), radix: 16);
  return Color(value | 0xFF000000);
}

/// 節點顯示圖示：`icon_name`（範本識別字）優先，無法解析時退回
/// `template_type` 對應範本圖示。
IconData resolveNodeIcon(Node node) {
  final String? iconName = node.iconName;
  if (iconName != null) {
    for (final SpaceTemplateData data in kSpaceTemplateData) {
      if (data.iconName == iconName) {
        return templateIcon(data.type);
      }
    }
  }
  return templateIcon(TemplateTypeStorage.fromStorage(node.templateType));
}

/// 節點顯示顏色：`color_hex` 優先，為 null（或非 `#RRGGBB`）時退回
/// `template_type` 對應範本顏色。
///
/// 呈現層不得因單筆壞資料崩潰：非法顏色退回範本顏色，並以
/// [FlutterError.reportError] 上報（不靜默）。嚴格驗證由寫入邊界的
/// [parseColorHex]（經 repository）把關。
Color resolveNodeColor(Node node) {
  final String? colorHex = node.colorHex;
  if (colorHex != null && colorHex.isNotEmpty) {
    if (isValidColorHex(colorHex)) {
      return parseColorHex(colorHex);
    }
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: ArgumentError.value(colorHex, 'colorHex', '顏色格式應為 #RRGGBB'),
        stack: StackTrace.current,
        library: 'space_template',
        context: ErrorDescription(
          "解析 nodes.color_hex 失敗，退回範本顏色（node: ${node.id}）",
        ),
      ),
    );
  }
  return templateColor(TemplateTypeStorage.fromStorage(node.templateType));
}

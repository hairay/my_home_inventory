import 'package:my_home_inventory/core/database/tables/enums.dart';

/// 8 大空間範本的資料定義（領域層，純 Dart、不含任何 Flutter UI）。
///
/// 供建立空間（寫入 `nodes.icon_name`／`nodes.color_hex`）與呈現層
/// （圖示、顏色的對應）共用：
///
/// * [label]：範本選擇器顯示名稱（唯一）。
/// * [defaultName]：建立空間時名稱對話框的預填值。
/// * [iconName]：寫入 `nodes.icon_name` 的圖示識別字（範本型別的
///   儲存值，如 `'FRIDGE'`）。
/// * [colorHex]：預設主題色（`#RRGGBB`，寫入 `nodes.color_hex`）。
final class SpaceTemplateData {
  final TemplateType type;
  final String label;
  final String defaultName;
  final String iconName;
  final String colorHex;

  const SpaceTemplateData({
    required this.type,
    required this.label,
    required this.defaultName,
    required this.iconName,
    required this.colorHex,
  });
}

/// 恰為 8 個、涵蓋全部 [TemplateType]、label 唯一的範本常數清單
/// （PRD §3 頁面 2）。
const List<SpaceTemplateData> kSpaceTemplateData = <SpaceTemplateData>[
  SpaceTemplateData(
    type: TemplateType.fridge,
    label: '冰箱',
    defaultName: '冰箱',
    iconName: 'FRIDGE',
    colorHex: '#42A5F5',
  ),
  SpaceTemplateData(
    type: TemplateType.pantry,
    label: '儲藏室',
    defaultName: '儲藏室',
    iconName: 'PANTRY',
    colorHex: '#FFA726',
  ),
  SpaceTemplateData(
    type: TemplateType.bookshelf,
    label: '書架',
    defaultName: '書架',
    iconName: 'BOOKSHELF',
    colorHex: '#8D6E63',
  ),
  SpaceTemplateData(
    type: TemplateType.closet,
    label: '衣櫃',
    defaultName: '衣櫃',
    iconName: 'CLOSET',
    colorHex: '#7E57C2',
  ),
  SpaceTemplateData(
    type: TemplateType.meds,
    label: '藥箱',
    defaultName: '藥箱',
    iconName: 'MEDS',
    colorHex: '#EF5350',
  ),
  SpaceTemplateData(
    type: TemplateType.movingBox,
    label: '搬家箱',
    defaultName: '搬家箱',
    iconName: 'MOVING_BOX',
    colorHex: '#66BB6A',
  ),
  SpaceTemplateData(
    type: TemplateType.collection,
    label: '收藏櫃',
    defaultName: '收藏櫃',
    iconName: 'COLLECTION',
    colorHex: '#EC407A',
  ),
  SpaceTemplateData(
    type: TemplateType.custom,
    label: '自訂',
    defaultName: '新空間',
    iconName: 'CUSTOM',
    colorHex: '#78909C',
  ),
];

/// 以範本型別取得對應的 [SpaceTemplateData]；每個型別皆可解析。
SpaceTemplateData spaceTemplateDataFor(TemplateType type) => kSpaceTemplateData
    .firstWhere((SpaceTemplateData data) => data.type == type);

/// 是否為合法的 `#RRGGBB` 顏色字串。
///
/// 置於領域層供兩處共用：寫入邊界（repository 拒絕非法值）與呈現層
/// （解析失敗時退回範本顏色並上報）。
bool isValidColorHex(String value) =>
    RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(value);

/// 空間／容器內容頁的瀏覽模式（PRD v1.3 §3.3：網格／條列視圖切換）。
enum ViewMode { grid, list }

/// 預設瀏覽模式：條列。
const ViewMode kDefaultViewMode = ViewMode.list;

/// 由儲存值還原 [ViewMode]；未知或空值回傳 null（呼叫端回退預設）。
ViewMode? tryParseViewMode(String? raw) {
  for (final ViewMode mode in ViewMode.values) {
    if (mode.name == raw) {
      return mode;
    }
  }
  return null;
}

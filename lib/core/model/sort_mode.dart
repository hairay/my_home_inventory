/// 容器內容頁的物品排序方式（PRD v1.3 §3.3：排序與篩選列）。
enum SortMode { name, expiry, quantity, updatedAt }

/// 預設排序：品名。
const SortMode kDefaultSortMode = SortMode.name;

/// 由儲存值還原 [SortMode]；未知或空值回傳 null（呼叫端回退預設）。
SortMode? tryParseSortMode(String? raw) {
  for (final SortMode mode in SortMode.values) {
    if (mode.name == raw) {
      return mode;
    }
  }
  return null;
}

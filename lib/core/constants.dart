/// 專案層級常數（單一事實來源）。
///
/// 測試與功能程式碼都引用這裡的值，確保行為一致且調整時不需散落各處修改。
library;

/// 軟刪除資料在資源回收桶保留的天數；超過後由 purge job 硬刪除
/// （DATABASE_DESIGN.md §4.3）。
const int kSoftDeleteRetentionDays = 30;

/// 搜尋兩條路由（FTS trigram 與 LIKE fallback）共用的結果筆數上限
/// （DATABASE_DESIGN.md §3.2 的 `LIMIT 100`）。
const int kSearchResultLimit = 100;

/// 路由到 FTS5 trigram 查詢的最短查詢長度（以 Unicode rune 計）。
/// trigram tokenizer 無法回答 1–2 字查詢，短查詢改走 LIKE
/// （DATABASE_DESIGN.md §3.2）。
const int kMinTrigramQueryLength = 3;

/// SQLite 資料庫檔名，位於 `getApplicationDocumentsDirectory()` 之下。
const String kDatabaseFileName = 'my_home_inventory.db';

/// 到期提醒的預設提前天數（PRD：提醒天數 1–30、預設 3）。物品未指定
/// `remind_days_before` 時，效期狀態判斷與「新增物品」表單皆以此為準。
const int kDefaultRemindDaysBefore = 3;

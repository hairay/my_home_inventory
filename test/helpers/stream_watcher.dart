import 'dart:async';

/// 測試 drift `watch` stream 的工具：把 stream 的所有事件鏡射到內部
/// broadcast controller，讓測試以「先取得 Future、再執行寫入、最後
/// await」的順序逐一斷言每次資料變更的 emission。
///
/// 這個模式同時避開兩個 `emitsInOrder` 直連 drift stream 的陷阱：
/// 1. 初始 fetch 與第一個寫入並發時，drift 會取消初始查詢直接吐出最新
///    狀態，事件順序不可預期；
/// 2. 取消訂閱再重新 listen 時，drift 會把快取的舊資料再推一次。
final class StreamWatcher<T> {
  StreamWatcher(Stream<T> stream) {
    _subscription = stream.listen(_events.add, onError: _events.addError);
  }

  final StreamController<T> _events = StreamController<T>.broadcast();
  late final StreamSubscription<T> _subscription;

  /// 等待下一筆事件。第一筆事件為訂閱當下的查詢結果（初始狀態）。
  ///
  /// 務必先取得此 Future 再執行會觸發 emission 的資料庫寫入，
  /// 否則事件會被丟棄（broadcast 無監聽者時）。
  Future<T> next() => _events.stream.first;

  /// 停止訂閱。
  Future<void> dispose() => _subscription.cancel();
}

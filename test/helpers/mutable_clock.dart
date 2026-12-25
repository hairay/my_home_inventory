import 'package:my_home_inventory/core/utils/clock.dart';

/// 可變動的測試用 [Clock]：讓測試在 App 不重啟的前提下推進時間（例如
/// 跨午夜後回前景），驗證 `todayProvider` 經生命週期事件重新計算的行為。
///
/// 搭配 `pumpApp(tester, db: db, overrides: [
///   clockProvider.overrideWithValue(clock),
/// ])` 注入（後者優先於 pumpApp 的預設 FixedClock）。
final class MutableClock implements Clock {
  MutableClock(this.time);

  /// 目前的時間；測試可直接改寫或經 [advanceTo] 推進。
  DateTime time;

  /// 把時間推進到 [newTime]。
  void advanceTo(DateTime newTime) {
    time = newTime;
  }

  @override
  DateTime now() => time;
}

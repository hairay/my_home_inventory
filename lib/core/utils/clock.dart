/// Injectable time source for repositories and services.
///
/// Production code uses [SystemClock]; tests inject a fixed implementation so
/// that `updated_at` / `deleted_at` timestamps (Unix epoch milliseconds UTC,
/// see DATABASE_DESIGN.md) are deterministic.
///
/// [SystemClock.now] 回傳**本地時間**（`DateTime.now()`，不得 `toUtc()`）：
/// 日曆日（今天／明天）由 `calendarDate`（core/utils/calendar_date.dart）取
/// 本地年月日元件計算；epoch 毫秒時間戳與時區無關，不受影響。
abstract class Clock {
  const Clock();

  /// Returns the current point in time.
  DateTime now();
}

/// Default [Clock] backed by the real system clock.
class SystemClock implements Clock {
  const SystemClock();

  @override
  DateTime now() => DateTime.now();
}

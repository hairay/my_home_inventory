/// Injectable time source for repositories and services.
///
/// Production code uses [SystemClock]; tests inject a fixed implementation so
/// that `updated_at` / `deleted_at` timestamps (Unix epoch milliseconds UTC,
/// see DATABASE_DESIGN.md) are deterministic.
abstract class Clock {
  const Clock();

  /// Returns the current point in time.
  DateTime now();
}

/// Default [Clock] backed by the real system clock.
class SystemClock implements Clock {
  const SystemClock();

  @override
  DateTime now() => DateTime.now().toUtc();
}

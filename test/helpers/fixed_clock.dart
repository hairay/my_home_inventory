import 'package:my_home_inventory/core/utils/clock.dart';

/// Test [Clock] that always returns the same [time], making repository
/// timestamps (`updated_at`, `deleted_at`, …) deterministic.
class FixedClock implements Clock {
  const FixedClock(this.time);

  final DateTime time;

  @override
  DateTime now() => time;
}

enum AppLockTimeout {
  immediate(0, '立即上鎖'),
  oneMinute(60, '1 分鐘後'),
  fiveMinutes(300, '5 分鐘後');

  const AppLockTimeout(this.seconds, this.labelZh);

  final int seconds;
  final String labelZh;

  Duration get duration => Duration(seconds: seconds);

  static AppLockTimeout fromSeconds(int? raw) {
    for (final value in AppLockTimeout.values) {
      if (value.seconds == raw) {
        return value;
      }
    }
    return AppLockTimeout.immediate;
  }
}

enum BiometricAuthOutcome {
  authenticated,
  failedOrCancelled,
  notAvailable,
}

/// Determine whether the app should lock upon returning from the background.
bool shouldLockAfterBackground({
  required bool appLockEnabled,
  required DateTime? backgroundedAt,
  required DateTime resumedAt,
  required AppLockTimeout timeout,
}) {
  if (!appLockEnabled || backgroundedAt == null) {
    return false;
  }
  final elapsed = resumedAt.difference(backgroundedAt);
  if (elapsed.isNegative) {
    return timeout == AppLockTimeout.immediate;
  }
  return elapsed >= timeout.duration;
}

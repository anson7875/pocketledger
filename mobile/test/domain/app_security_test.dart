import 'package:flutter_test/flutter_test.dart';
import 'package:pocketledger_mobile/domain/app_security.dart';

void main() {
  group('AppLockTimeout.fromSeconds', () {
    test('maps supported seconds and falls back to immediate', () {
      expect(AppLockTimeout.fromSeconds(0), AppLockTimeout.immediate);
      expect(AppLockTimeout.fromSeconds(60), AppLockTimeout.oneMinute);
      expect(AppLockTimeout.fromSeconds(300), AppLockTimeout.fiveMinutes);
      expect(AppLockTimeout.fromSeconds(null), AppLockTimeout.immediate);
      expect(AppLockTimeout.fromSeconds(99), AppLockTimeout.immediate);
    });
  });

  group('shouldLockAfterBackground', () {
    final t0 = DateTime(2026, 12, 14, 12, 0, 0);

    test('returns false when app lock is disabled or backgroundedAt is null',
        () {
      expect(
        shouldLockAfterBackground(
          appLockEnabled: false,
          backgroundedAt: t0,
          resumedAt: t0.add(const Duration(minutes: 10)),
          timeout: AppLockTimeout.immediate,
        ),
        isFalse,
      );
      expect(
        shouldLockAfterBackground(
          appLockEnabled: true,
          backgroundedAt: null,
          resumedAt: t0,
          timeout: AppLockTimeout.immediate,
        ),
        isFalse,
      );
    });

    test('immediate timeout locks on any non-negative resume', () {
      expect(
        shouldLockAfterBackground(
          appLockEnabled: true,
          backgroundedAt: t0,
          resumedAt: t0,
          timeout: AppLockTimeout.immediate,
        ),
        isTrue,
      );
    });

    test('grace period timeouts respect exact boundary seconds', () {
      expect(
        shouldLockAfterBackground(
          appLockEnabled: true,
          backgroundedAt: t0,
          resumedAt: t0.add(const Duration(seconds: 59)),
          timeout: AppLockTimeout.oneMinute,
        ),
        isFalse,
      );
      expect(
        shouldLockAfterBackground(
          appLockEnabled: true,
          backgroundedAt: t0,
          resumedAt: t0.add(const Duration(seconds: 60)),
          timeout: AppLockTimeout.oneMinute,
        ),
        isTrue,
      );
      expect(
        shouldLockAfterBackground(
          appLockEnabled: true,
          backgroundedAt: t0,
          resumedAt: t0.add(const Duration(seconds: 299)),
          timeout: AppLockTimeout.fiveMinutes,
        ),
        isFalse,
      );
      expect(
        shouldLockAfterBackground(
          appLockEnabled: true,
          backgroundedAt: t0,
          resumedAt: t0.add(const Duration(seconds: 300)),
          timeout: AppLockTimeout.fiveMinutes,
        ),
        isTrue,
      );
    });

    test('handles negative clock drift safely', () {
      expect(
        shouldLockAfterBackground(
          appLockEnabled: true,
          backgroundedAt: t0,
          resumedAt: t0.subtract(const Duration(seconds: 5)),
          timeout: AppLockTimeout.oneMinute,
        ),
        isFalse,
      );
      expect(
        shouldLockAfterBackground(
          appLockEnabled: true,
          backgroundedAt: t0,
          resumedAt: t0.subtract(const Duration(seconds: 5)),
          timeout: AppLockTimeout.immediate,
        ),
        isTrue,
      );
    });
  });
}

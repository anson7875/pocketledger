import 'dart:async';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/app_security.dart';
import '../../providers/app_providers.dart';
import '../theme/bento_theme.dart';

/// Wraps the application navigator to enforce local biometric/PIN unlock on
/// cold start and background resume, plus an optional background privacy cover.
class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate>
    with WidgetsBindingObserver {
  bool _isAuthenticating = false;
  bool _showBackgroundShield = false;
  DateTime? _backgroundedAt;
  BiometricAuthOutcome? _lastOutcome;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (ref.read(appLockedProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ref.read(appLockedProvider)) {
          unawaited(_triggerUnlock());
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final externalAuthActive = ref.read(appSecurityAuthInProgressProvider);
    switch (state) {
      case AppLifecycleState.inactive:
        if (!_isAuthenticating && !externalAuthActive) {
          if (ref.read(backgroundPrivacyShieldProvider)) {
            setState(() => _showBackgroundShield = true);
          }
        }
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        if (!_isAuthenticating && !externalAuthActive) {
          if (ref.read(backgroundPrivacyShieldProvider) &&
              !_showBackgroundShield) {
            setState(() => _showBackgroundShield = true);
          }
          if (ref.read(appLockEnabledProvider)) {
            _backgroundedAt ??= ref.read(appClockProvider)();
          }
        }
      case AppLifecycleState.resumed:
        if (_showBackgroundShield) {
          setState(() => _showBackgroundShield = false);
        }
        if (_isAuthenticating || externalAuthActive) {
          return;
        }
        final backgroundedAt = _backgroundedAt;
        _backgroundedAt = null;
        final shouldLock = shouldLockAfterBackground(
          appLockEnabled: ref.read(appLockEnabledProvider),
          backgroundedAt: backgroundedAt,
          resumedAt: ref.read(appClockProvider)(),
          timeout: ref.read(appLockTimeoutProvider),
        );
        if (shouldLock) {
          ref.read(appLockedProvider.notifier).state = true;
          unawaited(_triggerUnlock());
        }
      case AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _triggerUnlock() async {
    if (_isAuthenticating || !mounted) {
      return;
    }
    setState(() {
      _isAuthenticating = true;
      _errorMessage = null;
    });
    ref.read(appSecurityAuthInProgressProvider.notifier).state = true;

    try {
      final outcome = await ref
          .read(localAppSecurityProvider)
          .authenticate(reason: '請驗證身分以解鎖 PocketLedger');
      if (!mounted) {
        return;
      }
      if (outcome == BiometricAuthOutcome.authenticated) {
        ref.read(appLockedProvider.notifier).state = false;
        setState(() {
          _lastOutcome = null;
          _errorMessage = null;
        });
      } else {
        ref.read(appLockedProvider.notifier).state = true;
        setState(() {
          _lastOutcome = outcome;
          _errorMessage = outcome == BiometricAuthOutcome.notAvailable
              ? '此裝置目前未啟用生物辨識或系統解鎖密碼。'
              : '驗證未完成，請點擊下方按鈕重試。';
        });
      }
    } finally {
      _backgroundedAt = null;
      if (mounted) {
        ref.read(appSecurityAuthInProgressProvider.notifier).state = false;
        setState(() => _isAuthenticating = false);
      }
    }
  }

  Future<void> _disableLockWhenUnavailable() async {
    await ref.read(settingsServiceProvider).setAppLockEnabled(false);
    if (!mounted) {
      return;
    }
    ref.read(appLockEnabledProvider.notifier).state = false;
    ref.read(appLockedProvider.notifier).state = false;
    setState(() {
      _lastOutcome = null;
      _errorMessage = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isLocked = ref.watch(appLockedProvider);
    final showShield = _showBackgroundShield && !isLocked;
    final obscured = isLocked || showShield;

    return Stack(
      children: [
        IgnorePointer(
          ignoring: obscured,
          child: ExcludeSemantics(
            excluding: obscured,
            child: widget.child,
          ),
        ),
        if (showShield) const _BackgroundPrivacyShield(),
        if (isLocked)
          _LockScreenOverlay(
            isAuthenticating: _isAuthenticating,
            errorMessage: _errorMessage,
            showDisableFallback:
                _lastOutcome == BiometricAuthOutcome.notAvailable,
            onUnlockTap: _triggerUnlock,
            onDisableTap: _disableLockWhenUnavailable,
          ),
      ],
    );
  }
}

class _BackgroundPrivacyShield extends StatelessWidget {
  const _BackgroundPrivacyShield();

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;

    return Positioned.fill(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          color: brightness == Brightness.dark
              ? BentoColors.darkScaffold.withValues(alpha: 0.96)
              : BentoColors.lightScaffold.withValues(alpha: 0.96),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    gradient: LinearGradient(
                      colors: brightness == Brightness.dark
                          ? BentoColors.heroGradientDark
                          : BentoColors.heroGradientLight,
                    ),
                  ),
                  child: const Icon(
                    Icons.shield_outlined,
                    size: 34,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '隱私保護中',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LockScreenOverlay extends StatelessWidget {
  const _LockScreenOverlay({
    required this.isAuthenticating,
    required this.errorMessage,
    required this.showDisableFallback,
    required this.onUnlockTap,
    required this.onDisableTap,
  });

  final bool isAuthenticating;
  final String? errorMessage;
  final bool showDisableFallback;
  final VoidCallback onUnlockTap;
  final VoidCallback onDisableTap;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final colorScheme = Theme.of(context).colorScheme;

    return Positioned.fill(
      child: Material(
        color: brightness == Brightness.dark
            ? BentoColors.darkScaffold
            : BentoColors.lightScaffold,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            gradient: LinearGradient(
                              colors: brightness == Brightness.dark
                                  ? BentoColors.heroGradientDark
                                  : BentoColors.heroGradientLight,
                            ),
                          ),
                          child: const Icon(
                            Icons.lock_outline_rounded,
                            size: 30,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'PocketLedger 已鎖定',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '請使用指紋、臉部辨識或裝置密碼解鎖',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (errorMessage != null) ...[
                          const SizedBox(height: 14),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: BentoColors.expenseColor(brightness)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              errorMessage!,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: BentoColors.expenseColor(brightness),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: isAuthenticating ? null : onUnlockTap,
                            icon: const Icon(Icons.fingerprint_rounded),
                            label: Text(
                              isAuthenticating ? '驗證中…' : '立即解鎖',
                            ),
                          ),
                        ),
                        if (showDisableFallback) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              onPressed: onDisableTap,
                              child: const Text('停用應用程式鎖定'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

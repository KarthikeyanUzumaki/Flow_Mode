import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/constants/app_constants.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/services/google_auth_service.dart';

/// Minimalist sign-in gate shown cleanly after splash until the user signs in
/// with Google or chooses to continue offline.
class GoogleSignInGateScreen extends ConsumerWidget {
  const GoogleSignInGateScreen({super.key});

  /// Test-only hook used by app-level tests that jump directly to `/today`.
  @visibleForTesting
  static bool skipInTests = false;

  /// Returns whether the gate must obscure the app shell for [authState].
  static bool shouldShowGate(GoogleAuthState authState) {
    return shouldShowGateForFlags(
      isInitializing: authState.isInitializing,
      isSignedIn: authState.isSignedIn,
      isOfflineAcknowledged: authState.isOfflineAcknowledged,
    );
  }

  /// Granular check used by `FlowModeApp` to avoid watching full [GoogleAuthState].
  static bool shouldShowGateForFlags({
    required bool isInitializing,
    required bool isSignedIn,
    required bool isOfflineAcknowledged,
  }) {
    if (skipInTests) return false;
    return isInitializing || (!isSignedIn && !isOfflineAcknowledged);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(googleAuthProvider);
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Center(
          child: authState.isInitializing
              ? SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: colors.textSecondary,
                  ),
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xxxl,
                      vertical: AppSpacing.xxl,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Semantics(
                          label: 'Flow Mode logo',
                          image: true,
                          child: Image.asset(
                            'assets/images/logo.png',
                            width: 64,
                            height: 64,
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.medium,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        Text(
                          AppConstants.appName,
                          textAlign: TextAlign.center,
                          style: textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'Sync your tasks effortlessly across devices',
                          textAlign: TextAlign.center,
                          style: textTheme.bodyMedium?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                        if (authState.errorMessage != null) ...[
                          const SizedBox(height: AppSpacing.lg),
                          Text(
                            authState.errorMessage!,
                            textAlign: TextAlign.center,
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.accent,
                            ),
                          ),
                        ],
                        const SizedBox(height: AppSpacing.xxl),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: colors.textPrimary,
                              foregroundColor: colors.background,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(28),
                              ),
                            ),
                            onPressed: authState.isBusy
                                ? null
                                : () => ref
                                    .read(googleAuthProvider.notifier)
                                    .signIn(),
                            child: authState.isBusy
                                ? SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: colors.background,
                                    ),
                                  )
                                : const Text('Continue with Google'),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: colors.textSecondary,
                          ),
                          onPressed: authState.isBusy
                              ? null
                              : () => ref
                                  .read(googleAuthProvider.notifier)
                                  .acknowledgeOfflineMode(),
                          child: const Text('Continue Offline'),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/google_auth_config.dart';

/// OAuth scope required to read and complete items in Google Tasks.
const String kGoogleTasksScope = 'https://www.googleapis.com/auth/tasks';

/// Preference key recording that the user chose offline-first usage on launch.
const String kOfflineModeAcknowledgedPrefKey = 'offline_mode_acknowledged';

/// Minimal representation of a signed-in Google user account.
@immutable
class GoogleUserSummary {
  const GoogleUserSummary({
    required this.id,
    required this.email,
    this.displayName,
    this.photoUrl,
  });

  final String id;
  final String email;
  final String? displayName;
  final String? photoUrl;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GoogleUserSummary &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          email == other.email &&
          displayName == other.displayName &&
          photoUrl == other.photoUrl;

  @override
  int get hashCode => Object.hash(id, email, displayName, photoUrl);
}

/// Immutable Riverpod state exposed by [GoogleAuthNotifier].
@immutable
class GoogleAuthState {
  const GoogleAuthState({
    this.currentUser,
    this.isInitializing = false,
    this.isBusy = false,
    this.isOfflineAcknowledged = false,
    this.errorMessage,
  });

  final GoogleUserSummary? currentUser;
  final bool isInitializing;
  final bool isBusy;
  final bool isOfflineAcknowledged;
  final String? errorMessage;

  bool get isSignedIn => currentUser != null;

  GoogleAuthState copyWith({
    GoogleUserSummary? currentUser,
    bool clearUser = false,
    bool? isInitializing,
    bool? isBusy,
    bool? isOfflineAcknowledged,
    String? errorMessage,
    bool clearError = false,
  }) {
    return GoogleAuthState(
      currentUser: clearUser ? null : (currentUser ?? this.currentUser),
      isInitializing: isInitializing ?? this.isInitializing,
      isBusy: isBusy ?? this.isBusy,
      isOfflineAcknowledged:
          isOfflineAcknowledged ?? this.isOfflineAcknowledged,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Exception thrown when an interactive Google Sign-In or scope grant fails.
class GoogleAuthFailure implements Exception {
  const GoogleAuthFailure(this.message, {this.isCanceled = false});

  final String message;
  final bool isCanceled;

  @override
  String toString() => message;
}

/// Abstraction over [GoogleSignIn.instance] so unit and widget tests can fake
/// Google Sign-In without invoking native Play Services channels.
abstract interface class GoogleAuthClient {
  bool get isConfigured;

  Stream<GoogleUserSummary?> get authStateChanges;

  Future<void> initialize();

  Future<GoogleUserSummary?> attemptLightweightAuthentication();

  Future<GoogleUserSummary> signIn({
    List<String> scopeHint = const <String>[kGoogleTasksScope],
  });

  Future<void> signOut();

  Future<Map<String, String>?> getAuthHeaders(
    List<String> scopes, {
    bool interactive = false,
  });
}

class _PluginGoogleAuthClient implements GoogleAuthClient {
  _PluginGoogleAuthClient();

  bool _initialized = false;
  Future<void>? _initializingFuture;
  GoogleSignInAccount? _currentAccount;
  StreamSubscription<GoogleSignInAuthenticationEvent>? _eventSub;
  final StreamController<GoogleUserSummary?> _userController =
      StreamController<GoogleUserSummary?>.broadcast();

  static GoogleUserSummary _toSummary(GoogleSignInAccount account) {
    return GoogleUserSummary(
      id: account.id,
      email: account.email,
      displayName: account.displayName,
      photoUrl: account.photoUrl,
    );
  }

  @override
  bool get isConfigured => GoogleAuthConfig.isConfigured;

  @override
  Stream<GoogleUserSummary?> get authStateChanges => _userController.stream;

  @override
  Future<void> initialize() {
    if (!isConfigured) return Future<void>.value();
    if (_initialized) return Future<void>.value();
    if (_initializingFuture != null) return _initializingFuture!;

    _initializingFuture = _doInitialize();
    return _initializingFuture!;
  }

  Future<void> _doInitialize() async {
    try {
      await GoogleSignIn.instance.initialize(
        serverClientId: GoogleAuthConfig.serverClientId,
      );
      _initialized = true;
      _eventSub ??= GoogleSignIn.instance.authenticationEvents.listen(
        (event) {
          switch (event) {
            case GoogleSignInAuthenticationEventSignIn(:final user):
              _currentAccount = user;
              _userController.add(_toSummary(user));
            case GoogleSignInAuthenticationEventSignOut():
              _currentAccount = null;
              _userController.add(null);
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          debugPrint('Google Sign-In authentication stream error: $error');
        },
      );
    } catch (e) {
      _initializingFuture = null;
      debugPrint('Google Sign-In initialize skipped: $e');
      rethrow;
    }
  }

  @override
  Future<GoogleUserSummary?> attemptLightweightAuthentication() async {
    if (!isConfigured) return null;
    await initialize();
    final pending = GoogleSignIn.instance.attemptLightweightAuthentication();
    if (pending == null) {
      return _currentAccount != null ? _toSummary(_currentAccount!) : null;
    }
    final account = await pending;
    _currentAccount = account;
    return account != null ? _toSummary(account) : null;
  }

  @override
  Future<GoogleUserSummary> signIn({
    List<String> scopeHint = const <String>[kGoogleTasksScope],
  }) async {
    if (!isConfigured) {
      throw const GoogleAuthFailure(
        'Google Sign-In is not configured. Set GOOGLE_SERVER_CLIENT_ID to your Google Cloud Web OAuth Client ID.',
      );
    }
    await initialize();
    if (!GoogleSignIn.instance.supportsAuthenticate()) {
      throw const GoogleAuthFailure(
        'Google Sign-In is not supported on this device.',
      );
    }

    try {
      final account = await GoogleSignIn.instance.authenticate(
        scopeHint: scopeHint,
      );
      _currentAccount = account;

      // Request the Google Tasks scope during interactive sign-in so
      // subsequent background syncs already hold valid authorization.
      if (scopeHint.isNotEmpty) {
        final existingHeaders =
            await account.authorizationClient.authorizationHeaders(
          scopeHint,
          promptIfNecessary: false,
        );
        if (existingHeaders == null) {
          await account.authorizationClient.authorizeScopes(scopeHint);
        }
      }

      return _toSummary(account);
    } on GoogleSignInException catch (e) {
      throw GoogleAuthFailure(
        _friendlyExceptionMessage(e),
        isCanceled: e.code == GoogleSignInExceptionCode.canceled,
      );
    }
  }

  @override
  Future<void> signOut() async {
    try {
      await initialize();
      await GoogleSignIn.instance.signOut();
    } finally {
      _currentAccount = null;
    }
  }

  @override
  Future<Map<String, String>?> getAuthHeaders(
    List<String> scopes, {
    bool interactive = false,
  }) async {
    final account = _currentAccount;
    if (account == null) return null;

    try {
      return await account.authorizationClient.authorizationHeaders(
        scopes,
        promptIfNecessary: interactive,
      );
    } on GoogleSignInException catch (e) {
      if (interactive) {
        throw GoogleAuthFailure(
          _friendlyExceptionMessage(e),
          isCanceled: e.code == GoogleSignInExceptionCode.canceled,
        );
      }
      return null;
    } catch (e) {
      debugPrint('Google authorization headers unavailable: $e');
      return null;
    }
  }

  String _friendlyExceptionMessage(GoogleSignInException error) {
    return switch (error.code) {
      GoogleSignInExceptionCode.canceled => 'Sign-in was canceled.',
      GoogleSignInExceptionCode.clientConfigurationError =>
        'Google Sign-In is not configured for this build.',
      GoogleSignInExceptionCode.providerConfigurationError =>
        'Google Play Services is unavailable or misconfigured.',
      GoogleSignInExceptionCode.uiUnavailable =>
        'Unable to open Google Sign-In UI right now.',
      GoogleSignInExceptionCode.interrupted =>
        'Google Sign-In was interrupted. Please try again.',
      GoogleSignInExceptionCode.userMismatch =>
        'Selected Google account does not match the active session.',
      _ => error.description ?? 'Google Sign-In failed. Please try again.',
    };
  }
}

final googleAuthClientProvider = Provider<GoogleAuthClient>((ref) {
  return _PluginGoogleAuthClient();
});

final googleAuthProvider =
    NotifierProvider<GoogleAuthNotifier, GoogleAuthState>(
  GoogleAuthNotifier.new,
);

/// Manages native Google Sign-In state and Google Tasks OAuth headers.
class GoogleAuthNotifier extends Notifier<GoogleAuthState> {
  StreamSubscription<GoogleUserSummary?>? _authSub;
  bool _bootstrapped = false;
  Future<SharedPreferences>? _prefsFuture;

  Future<SharedPreferences> _getPrefs() =>
      _prefsFuture ??= SharedPreferences.getInstance();

  @override
  GoogleAuthState build() {
    ref.onDispose(() {
      _authSub?.cancel();
      _authSub = null;
    });

    if (!_bootstrapped) {
      _bootstrapped = true;
      unawaited(Future<void>.microtask(_initializeSilently));
    }

    return const GoogleAuthState(isInitializing: true);
  }

  GoogleAuthClient get _client => ref.read(googleAuthClientProvider);

  Future<void> _initializeSilently() async {
    var offlineAck = false;
    GoogleUserSummary? restored;

    try {
      try {
        final prefs = await _getPrefs();
        offlineAck = prefs.getBool(kOfflineModeAcknowledgedPrefKey) ?? false;
      } catch (e) {
        debugPrint('Offline acknowledgement load skipped: $e');
      }

      if (_client.isConfigured) {
        await _client.initialize();
        _authSub ??= _client.authStateChanges.listen((user) {
          if (!ref.mounted) return;
          state = state.copyWith(
            currentUser: user,
            clearUser: user == null,
            clearError: true,
          );
        });

        restored = await _client.attemptLightweightAuthentication();
      }
    } catch (e) {
      // Offline boot or missing Play Services must never prevent app startup.
      debugPrint('Google Auth lightweight restore skipped: $e');
    } finally {
      if (ref.mounted) {
        state = state.copyWith(
          currentUser: restored,
          clearUser: restored == null,
          isInitializing: false,
          isOfflineAcknowledged: offlineAck,
          clearError: true,
        );
      }
    }
  }

  /// Marks offline-first launch acknowledged and persists the choice locally.
  Future<void> acknowledgeOfflineMode() async {
    state = state.copyWith(
      isOfflineAcknowledged: true,
      isInitializing: false,
      clearError: true,
    );
    try {
      final prefs = await _getPrefs();
      await prefs.setBool(kOfflineModeAcknowledgedPrefKey, true);
    } catch (e) {
      debugPrint('Offline acknowledgement save skipped: $e');
    }
  }

  /// Launches the interactive Google Sign-In & Tasks authorization flow.
  Future<bool> signIn() async {
    if (state.isBusy) return false;
    if (!_client.isConfigured) {
      state = state.copyWith(
        isBusy: false,
        errorMessage:
            'Google Sign-In is not configured. Set GOOGLE_SERVER_CLIENT_ID to your Google Cloud Web OAuth Client ID.',
      );
      return false;
    }
    state = state.copyWith(isBusy: true, clearError: true);

    try {
      await _client.initialize();
      _authSub ??= _client.authStateChanges.listen((user) {
        if (!ref.mounted) return;
        state = state.copyWith(
          currentUser: user,
          clearUser: user == null,
        );
      });

      final account = await _client.signIn(
        scopeHint: const <String>[kGoogleTasksScope],
      );
      if (!ref.mounted) return true;
      state = state.copyWith(
        currentUser: account,
        isBusy: false,
        clearError: true,
      );
      return true;
    } on GoogleAuthFailure catch (e) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        isBusy: false,
        errorMessage: e.isCanceled ? null : e.message,
        clearError: e.isCanceled,
      );
      return false;
    } catch (e) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        isBusy: false,
        errorMessage: 'Unable to sign in with Google right now.',
      );
      return false;
    }
  }

  /// Signs out of the active Google account cleanly and clears offline skip
  /// acknowledgement so the sign-in gate appears again.
  Future<void> signOut() async {
    if (state.isBusy) return;
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await _client.signOut();
    } catch (e) {
      debugPrint('Google sign-out warning: $e');
    }
    try {
      final prefs = await _getPrefs();
      await prefs.remove(kOfflineModeAcknowledgedPrefKey);
    } catch (e) {
      debugPrint('Offline acknowledgement clear skipped: $e');
    }
    if (!ref.mounted) return;
    state = const GoogleAuthState(
      isInitializing: false,
      isOfflineAcknowledged: false,
    );
  }

  /// Returns HTTP `Authorization` headers for Google Tasks API requests, or
  /// `null` when signed out, offline, or unauthorized.
  Future<Map<String, String>?> getAuthHeaders({
    bool interactive = false,
  }) async {
    if (!state.isSignedIn) return null;
    try {
      return await _client.getAuthHeaders(
        const <String>[kGoogleTasksScope],
        interactive: interactive,
      );
    } on GoogleAuthFailure catch (e) {
      if (interactive && ref.mounted && !e.isCanceled) {
        state = state.copyWith(errorMessage: e.message);
      }
      if (interactive) rethrow;
      return null;
    } catch (e) {
      debugPrint('Failed to resolve Google auth headers: $e');
      return null;
    }
  }
}

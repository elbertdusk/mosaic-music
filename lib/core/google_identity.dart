import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const googleWebClient = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');
const googleIOSClient = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');

bool validGoogleClient(String value) =>
    value.length <= 255 &&
    RegExp(
      r'^[0-9]+-[a-zA-Z0-9_-]+\.apps\.googleusercontent\.com$',
    ).hasMatch(value);

class NoSavedGoogleAccount implements Exception {
  const NoSavedGoogleAccount();
}

class GoogleSetupRequired implements Exception {
  const GoogleSetupRequired();
}

typedef GoogleExchange =
    Future<void> Function(String identity, String? access, String nonce);

/// The official mobile drivers accept a nonce when initialized. Configure
/// each explicit picker attempt with a fresh challenge, without registering
/// multiple listeners on GoogleSignIn.instance. Only Supabase grants a session.
class GooglePicker {
  GooglePicker(this.driver, {required this.ios});
  final GoogleSignInPlatform driver;
  final bool ios;
  bool _busy = false;

  Future<void> select({
    required String web,
    required String apple,
    required String Function() nonce,
    required GoogleExchange exchange,
    bool useSavedAccount = false,
  }) async {
    if (_busy) throw StateError('An account picker is already open.');
    if (!validGoogleClient(web) || (ios && !validGoogleClient(apple))) {
      throw const GoogleSetupRequired();
    }
    _busy = true;
    try {
      final raw = nonce();
      final challenge = sha256.convert(utf8.encode(raw)).toString();
      await driver.init(
        InitParameters(
          serverClientId: web,
          clientId: ios ? apple : null,
          nonce: challenge,
        ),
      );
      if (!driver.supportsAuthenticate()) throw const GoogleSetupRequired();
      // A second, explicitly chosen Android path. Never auto-retry a cancellation.
      if (useSavedAccount && ios) throw const GoogleSetupRequired();
      final result = useSavedAccount
          ? await driver.attemptLightweightAuthentication(
              const AttemptLightweightAuthenticationParameters(),
            )
          : await driver.authenticate(const AuthenticateParameters());
      if (result == null) throw const NoSavedGoogleAccount();
      final id = result.authenticationTokens.idToken;
      if (id == null || id.trim().isEmpty) throw const GoogleSetupRequired();
      String? access;
      if (ios) {
        // Use only the existing grant. Never open an additional consent flow.
        final auth = await driver.clientAuthorizationTokensForScopes(
          ClientAuthorizationTokensForScopesParameters(
            request: AuthorizationRequestDetails(
              scopes: const [],
              userId: result.user.id,
              email: result.user.email,
              promptIfUnauthorized: false,
            ),
          ),
        );
        access = auth?.accessToken;
      }
      await exchange(id, access, raw);
    } finally {
      _busy = false;
    }
  }
}

final _picker = GooglePicker(
  GoogleSignInPlatform.instance,
  ios: Platform.isIOS,
);
Future<void> selectGoogleAccount(
  SupabaseClient client,
  String web, {
  bool useSavedAccount = false,
}) async {
  await _picker.select(
    web: web,
    apple: googleIOSClient,
    useSavedAccount: useSavedAccount,
    nonce: client.auth.generateRawNonce,
    exchange: (identity, access, nonce) async {
      final result = await client.auth
          .signInWithIdToken(
            provider: OAuthProvider.google,
            idToken: identity,
            accessToken: access,
            nonce: nonce,
          )
          .timeout(const Duration(seconds: 25));
      if (result.session == null) throw StateError('Sign-in did not complete.');
    },
  );
}

Future<void> clearGoogleSelection() async {
  try {
    await GoogleSignInPlatform.instance.signOut(const SignOutParams());
  } catch (_) {
    // Local Supabase logout must still succeed after an interrupted picker.
  }
}

String googleIssue(Object error) {
  if (error is NoSavedGoogleAccount) {
    return 'No saved account available. Try Continue with Google. (G04)';
  }
  if (error is GoogleSignInException) {
    // Classify only fixed strings. Never forward arbitrary SDK errors to the UI.
    final description = error.description?.toLowerCase() ?? '';
    if (description.contains('developer console') ||
        description.contains('developer_error') ||
        description.contains('developer error')) {
      return 'Google reported a client configuration issue. Check the installed certificate and Web client. (G02)';
    }
    if (description.contains('no credential available')) {
      return 'No Google account is available to Mosaic. Check Play services. (G04)';
    }
    switch (error.code) {
      case GoogleSignInExceptionCode.canceled:
        return kDebugMode
            ? 'Google closed the picker before returning a token. Check sign-in settings or try a saved account. (G01)'
            : 'Google closed the account picker before sign-in finished. (G01)';
      case GoogleSignInExceptionCode.interrupted:
        return 'Account selection was interrupted. Try again.';
      case GoogleSignInExceptionCode.uiUnavailable:
        return 'The account picker is unavailable. Return to Mosaic and try again.';
      case GoogleSignInExceptionCode.providerConfigurationError:
        return 'Google Sign-In is unavailable. Check Google services on this device. (G03)';
      case GoogleSignInExceptionCode.clientConfigurationError:
        return 'Check the Google OAuth client and app signing certificate. (G02)';
      default:
        break;
    }
  }
  if (error is GoogleSetupRequired) {
    return 'Google Sign-In needs a configured mobile client and Web client ID.';
  }
  if (error is AuthException) {
    final message = error.message.toLowerCase();
    if (message.contains('audience')) {
      return 'Supabase rejected the Google client. Check the allowed Web client ID. (S01)';
    }
    if (message.contains('nonce')) {
      return 'Supabase could not match this sign-in attempt. Start a new one. (S02)';
    }
    return 'Supabase could not verify this Google sign-in. (S03)';
  }
  if (error is TimeoutException || error is SocketException) {
    return 'Check your connection and try again.';
  }
  return 'Could not finish Google Sign-In. Try again.';
}

import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _url = String.fromEnvironment('SUPABASE_URL');
const _key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
const _callback = 'app.elbertdusk.mosaic://auth/callback';
const _firebaseEnabled = bool.fromEnvironment('ENABLE_FIREBASE');
// Keep PKCE and the session on this device. Allow token renewal while a
// permitted audio session continues after the device locks.
const _storage = FlutterSecureStorage(
  iOptions: IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  ),
);

/// Keep the session and the one-time PKCE verifier out of shared preferences.
class _AuthVault extends LocalStorage implements GotrueAsyncStorage {
  const _AuthVault(this.prefix);
  final String prefix;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() => _storage.containsKey(key: '$prefix.session');

  @override
  Future<String?> accessToken() => getItem(key: 'session');

  @override
  Future<void> removePersistedSession() => removeItem(key: 'session');

  @override
  Future<void> persistSession(String value) =>
      setItem(key: 'session', value: value);

  @override
  Future<String?> getItem({required String key}) =>
      _storage.read(key: '$prefix.$key');

  @override
  Future<void> removeItem({required String key}) =>
      _storage.delete(key: '$prefix.$key');

  @override
  Future<void> setItem({required String key, required String value}) =>
      _storage.write(key: '$prefix.$key', value: value);
}

bool isMosaicAuthCallback(Uri uri) {
  if (uri.scheme != 'app.elbertdusk.mosaic' ||
      uri.host != 'auth' ||
      uri.path != '/callback' ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort ||
      uri.hasFragment) {
    return false;
  }
  // Accept one PKCE result only. Reject ambiguous duplicates and token links.
  final values = uri.queryParametersAll;
  if (values.keys.any(
        (key) => !const {
          'code',
          'error',
          'error_code',
          'error_description',
        }.contains(key),
      ) ||
      values.values.any((items) => items.length != 1)) {
    return false;
  }
  if (values.containsKey('code')) {
    return values.length == 1 && values['code']!.single.trim().isNotEmpty;
  }
  return values['error']?.single.trim().isNotEmpty == true;
}

/// Empty debug configuration is allowed for an offline build. Reject partial
/// configuration, secret keys and accidental distribution against development.
Future<SupabaseClient?> initializePlatform() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (_url.isEmpty && _key.isEmpty && kDebugMode) return null;
  const dev = 'https://axtmeyundmvaunyfxkjt.supabase.co';
  final uri = Uri.tryParse(_url);
  if (uri == null ||
      !_key.startsWith('sb_publishable_') ||
      !RegExp(r'^https://[a-z0-9]{20}\.supabase\.co$').hasMatch(_url) ||
      (kReleaseMode && _url == dev)) {
    throw StateError('Invalid Mosaic backend configuration.');
  }
  final vault = _AuthVault('mosaic.${uri.host}');
  final supabase = await Supabase.initialize(
    url: _url,
    publishableKey: _key,
    debug: false,
    authOptions: FlutterAuthClientOptions(
      authFlowType: AuthFlowType.pkce,
      detectSessionInUriPredicate: isMosaicAuthCallback,
      localStorage: vault,
      pkceAsyncStorage: vault,
    ),
  );
  final client = supabase.client;
  if (_firebaseEnabled && !kReleaseMode) {
    try {
      final app = await Firebase.initializeApp();
      if (app.options.projectId == 'subtle-sublime-519102-r7') {
        _messaging = FirebaseMessaging.instance;
        _watchSession(client);
      }
    } catch (_) {
      // Missing native Firebase files must not block auth or room access.
    }
  }
  return client;
}

Future<bool> signInWithGoogle() =>
    Supabase.instance.client.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: _callback,
      authScreenLaunchMode: LaunchMode.externalApplication,
    );

FirebaseMessaging? _messaging;
StreamSubscription<String>? _tokenChanges;
String? _subscribedUser;

bool get pushAvailable => _messaging != null;

/// A push is only a refresh hint. Load notification content through RLS.
Stream<void> get pushUpdates => !pushAvailable
    ? const Stream<void>.empty()
    : FirebaseMessaging.onMessage.map<void>((_) {});

void _watchSession(SupabaseClient client) {
  client.auth.onAuthStateChange.listen((event) async {
    if (event.event == AuthChangeEvent.signedOut) {
      if (_subscribedUser != null) await _clearLocalPush();
      return;
    }
    final id = event.session?.user.id;
    if (id == null || id == _subscribedUser) return;
    try {
      if (await _storage.read(key: 'mosaic.push.user') == id) {
        await _subscribe(id);
      }
    } catch (_) {
      // Retry when the user next opts in. Never log a device token.
    }
  }, onError: (Object _) {});
}

Future<void> _register(String id, String token) async {
  final client = Supabase.instance.client;
  if (client.auth.currentUser?.id != id || _subscribedUser != id) return;
  await client.rpc(
    'register_push_device',
    params: {'p_token': token, 'p_label': Platform.isIOS ? 'iOS' : 'Android'},
  );
}

// The worker sends to FCM HTTP v1 message.token. Moving to the SDK's
// register()/onRegistered API changes the identifier to a Firebase
// Installation ID and requires a coordinated native and sender migration.
Future<bool> _subscribe(String id) async {
  final messaging = _messaging;
  if (messaging == null) return false;
  final status =
      (await messaging.getNotificationSettings()).authorizationStatus;
  if (status != AuthorizationStatus.authorized &&
      status != AuthorizationStatus.provisional) {
    return false;
  }
  if (Platform.isIOS && await messaging.getAPNSToken() == null) return false;
  await messaging.setAutoInitEnabled(true);
  final token = await messaging.getToken();
  if (token == null || Supabase.instance.client.auth.currentUser?.id != id) {
    return false;
  }
  await _tokenChanges?.cancel();
  _subscribedUser = id;
  await _register(id, token);
  _tokenChanges = messaging.onTokenRefresh.listen((value) async {
    try {
      await _register(id, value);
    } catch (_) {
      // Retry after the next app launch.
    }
  }, onError: (Object _) {});
  await _storage.write(key: 'mosaic.push.user', value: id);
  return true;
}

/// Call only after an explicit settings action by the signed-in user.
Future<bool> enablePushNotifications() async {
  final messaging = _messaging;
  if (messaging == null) return false;
  final id = Supabase.instance.client.auth.currentUser?.id;
  if (id == null) return false;
  try {
    await messaging.requestPermission();
    return await _subscribe(id);
  } catch (_) {
    await _clearLocalPush();
    return false;
  }
}

Future<void> _clearLocalPush() async {
  _subscribedUser = null;
  await _tokenChanges?.cancel();
  _tokenChanges = null;
  try {
    await _storage.delete(key: 'mosaic.push.user');
    await _messaging?.setAutoInitEnabled(false);
    await _messaging?.deleteToken();
  } catch (_) {
    // A missing device registration must never prevent sign-out.
  }
}

/// Revoke the server binding while the session is still authenticated.
Future<void> disablePushNotifications() async {
  if (_messaging == null) return;
  try {
    await Supabase.instance.client.rpc('unregister_push_device');
  } finally {
    await _clearLocalPush();
  }
}

/// Saved consent is device- and account-specific.
Future<bool> isPushEnabled() async {
  if (_messaging == null) return false;
  final id = Supabase.instance.client.auth.currentUser?.id;
  return id != null && await _storage.read(key: 'mosaic.push.user') == id;
}

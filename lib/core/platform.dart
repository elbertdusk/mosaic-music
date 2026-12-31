import 'dart:typed_data' show BytesBuilder;
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'google_identity.dart';
import 'package:http/http.dart' as http;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _url = String.fromEnvironment('SUPABASE_URL');
const _key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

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

const _devHost = 'https://axtmeyundmvaunyfxkjt.supabase.co';
const _devStorage = 'mosaic.dev.publishable';
// Only a signed internal package may target the development host in AOT mode.
const internalDistribution = bool.fromEnvironment('MOSAIC_INTERNAL');
String? _bundledClient;

({String key, String web}) parseMobileSettings(String json) {
  final config = jsonDecode(json);
  if (config is! Map ||
      config.length != 2 ||
      config['SUPABASE_PUBLISHABLE_KEY'] is! String ||
      !isPublishableKey(config['SUPABASE_PUBLISHABLE_KEY']) ||
      config['GOOGLE_WEB_CLIENT_ID'] is! String ||
      !validGoogleClient(config['GOOGLE_WEB_CLIENT_ID'])) {
    throw const GoogleSetupRequired();
  }
  return (
    key: config['SUPABASE_PUBLISHABLE_KEY'] as String,
    web: config['GOOGLE_WEB_CLIENT_ID'] as String,
  );
}

const allowDebugSetup =
    kDebugMode && !internalDistribution && _url == '' && _key == '';

bool isPublishableKey(String value) =>
    RegExp(r'^sb_publishable_[A-Za-z0-9_-]{20,128}$').hasMatch(value);

/// Public debug builds contain no project key. Send only a publishable key to
/// the fixed development origin and verify Google support before persisting.
Future<bool> verifyDevelopmentKey(http.Client client, String value) async {
  if (!allowDebugSetup || !isPublishableKey(value)) return false;
  final request = http.Request('GET', Uri.parse('$_devHost/auth/v1/settings'))
    ..followRedirects = false
    ..headers['apikey'] = value;
  final response = await client.send(request);
  if (response.statusCode != 200) return false;
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response.stream) {
    if (bytes.length + chunk.length > 65536) return false;
    bytes.add(chunk);
  }
  final settings = jsonDecode(utf8.decode(bytes.takeBytes()));
  if (settings is! Map || settings['external'] is! Map) return false;
  final providers = settings['external'] as Map;
  return providers['google'] == true &&
      !providers.entries.any((e) => e.key != 'google' && e.value == true);
}

Future<SupabaseClient> connectDevelopment(String value) async {
  final client = http.Client();
  try {
    if (!await verifyDevelopmentKey(
      client,
      value,
    ).timeout(const Duration(seconds: 10))) {
      throw StateError('Check development project settings.');
    }
  } finally {
    client.close();
  }
  await _storage.write(key: _devStorage, value: value);
  return _initialize(_devHost, value);
}

Future<SupabaseClient?> initializePlatform() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (internalDistribution && Platform.isAndroid) {
    final config = parseMobileSettings(
      await rootBundle.loadString('mosaic.mobile.json', cache: false),
    );
    _bundledClient = config.web;
    return _initialize(_devHost, config.key);
  }
  if (allowDebugSetup) {
    final saved = await _storage.read(key: _devStorage);
    if (saved == null || !isPublishableKey(saved)) return null;
    return _initialize(_devHost, saved);
  }
  return _initialize(_url, _key);
}

Future<SupabaseClient> _initialize(String url, String key) async {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !isPublishableKey(key) ||
      !RegExp(r'^https://[a-z0-9]{20}\.supabase\.co$').hasMatch(url) ||
      (kReleaseMode &&
          url == _devHost &&
          !(internalDistribution &&
              Platform.isAndroid &&
              _bundledClient != null))) {
    throw StateError('Invalid Mosaic backend configuration.');
  }
  final vault = _AuthVault('mosaic.${uri.host}');
  final supabase = await Supabase.initialize(
    url: url,
    publishableKey: key,
    debug: false,
    authOptions: FlutterAuthClientOptions(
      authFlowType: AuthFlowType.pkce,
      detectSessionInUri: false,
      localStorage: vault,
      pkceAsyncStorage: vault,
    ),
  );
  final client = supabase.client;
  if (_firebaseEnabled || (internalDistribution && Platform.isAndroid)) {
    try {
      final options = internalDistribution && Platform.isAndroid
          ? parseAndroidFirebase(
              await rootBundle.loadString('mosaic.firebase.json', cache: false),
            )
          : null;
      final app = await Firebase.initializeApp(options: options);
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

// Only a timestamp survives an OS-initiated process restart. This changes
// presentation only. A session always requires a verified token exchange.
const _pendingGoogle = 'mosaic.google.started';
bool recentGoogleLaunch(String? stamp, DateTime now) {
  final start = DateTime.tryParse(stamp ?? '');
  if (start == null) return false;
  final age = now.difference(start);
  return !age.isNegative && age < const Duration(minutes: 10);
}

Future<bool> restoreGoogleLaunch() async {
  try {
    return recentGoogleLaunch(
      await _storage.read(key: _pendingGoogle),
      DateTime.now(),
    );
  } catch (_) {
    return false;
  }
}

Future<void> finishGoogleLaunch() async {
  try {
    await _storage.delete(key: _pendingGoogle);
  } catch (_) {
    // A stale marker expires automatically and never grants access.
  }
}

const _googleDevClient = 'mosaic.dev.google.web';

Future<String> configuredGoogleWebClient() async {
  if (_bundledClient != null) return _bundledClient!;
  if (!allowDebugSetup || googleWebClient.isNotEmpty) return googleWebClient;
  return await _storage.read(key: _googleDevClient) ?? '';
}

Future<void> saveGoogleWebClient(String value) async {
  if (!allowDebugSetup || !validGoogleClient(value)) {
    throw const GoogleSetupRequired();
  }
  await _storage.write(key: _googleDevClient, value: value);
}

Future<void> signInWithGoogle({bool useSavedAccount = false}) async {
  final web = await configuredGoogleWebClient();
  if (!validGoogleClient(web)) throw const GoogleSetupRequired();
  await _storage.write(
    key: _pendingGoogle,
    value: DateTime.now().toUtc().toIso8601String(),
  );
  try {
    await selectGoogleAccount(
      Supabase.instance.client,
      web,
      useSavedAccount: useSavedAccount,
    );
  } finally {
    await finishGoogleLaunch();
  }
}

FirebaseOptions parseAndroidFirebase(String source) {
  final data = jsonDecode(source);
  if (data is! Map ||
      data.length != 4 ||
      data['projectId'] != 'subtle-sublime-519102-r7' ||
      data['messagingSenderId'] is! String ||
      !RegExp(r'^[0-9]+$').hasMatch(data['messagingSenderId']) ||
      data['appId'] is! String ||
      !(data['appId'] as String).startsWith(
        '1:${data['messagingSenderId']}:android:',
      ) ||
      data['apiKey'] is! String ||
      !(data['apiKey'] as String).startsWith('AIza')) {
    throw const FormatException('Invalid Firebase client configuration');
  }
  return FirebaseOptions(
    apiKey: data['apiKey'],
    appId: data['appId'],
    messagingSenderId: data['messagingSenderId'],
    projectId: data['projectId'],
  );
}

FirebaseMessaging? _messaging;
Stream<void> get pushOpens => !pushAvailable
    ? const Stream<void>.empty()
    : FirebaseMessaging.onMessageOpenedApp
          .where((event) => event.data['type'] == 'notifications_changed')
          .map<void>((_) {});
Future<bool> initialPushOpen() async {
  try {
    final message = await _messaging?.getInitialMessage();
    return message?.data['type'] == 'notifications_changed';
  } catch (_) {
    return false;
  }
}

StreamSubscription<String>? _tokenChanges;
String? _subscribedUser;

bool get pushAvailable => _messaging != null;

/// A push is only a refresh hint. Load notification content through RLS.
Stream<void> get pushUpdates => !pushAvailable
    ? const Stream<void>.empty()
    : FirebaseMessaging.onMessage.map<void>((_) {});

void _watchSession(SupabaseClient client) {
  Future<void> restore(String? id) async {
    if (id == null || _subscribedUser == id) return;
    try {
      if (await _storage.read(key: 'mosaic.push.user') == id &&
          client.auth.currentUser?.id == id) {
        await _subscribe(id);
      }
    } catch (_) {
      /* Retry after the next session refresh. */
    }
  }

  unawaited(restore(client.auth.currentUser?.id));
  client.auth.onAuthStateChange.listen((event) async {
    if (event.event == AuthChangeEvent.signedOut) {
      if (_subscribedUser != null) await _clearLocalPush();
      return;
    }
    if (event.event != AuthChangeEvent.initialSession)
      await restore(event.session?.user.id);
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
  if (Platform.isIOS) {
    // APNs registration can lag behind the first permission grant.
    for (var attempt = 0; await messaging.getAPNSToken() == null; attempt++) {
      if (attempt >= 8) return false;
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }
  final client = Supabase.instance.client;
  if (client.auth.currentUser?.id != id) return false;
  await messaging.setAutoInitEnabled(true);
  final token = await messaging.getToken();
  if (token == null || Supabase.instance.client.auth.currentUser?.id != id) {
    return false;
  }
  await _tokenChanges?.cancel();
  if (client.auth.currentUser?.id != id) return false;
  _subscribedUser = id;
  try {
    await _register(id, token);
  } catch (_) {
    if (_subscribedUser == id) _subscribedUser = null;
    rethrow;
  }
  if (client.auth.currentUser?.id != id || _subscribedUser != id) return false;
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

String _promptKey(String id) => 'mosaic.push.choice.$id';

Future<bool> shouldOfferPush(String id) async {
  if (!pushAvailable || Supabase.instance.client.auth.currentUser?.id != id)
    return false;
  return await _storage.read(key: 'mosaic.push.user') != id &&
      await _storage.read(key: _promptKey(id)) == null;
}

Future<void> skipPushOffer(String id) =>
    _storage.write(key: _promptKey(id), value: 'dismissed');

Future<bool> pushPermissionGranted() async {
  final mode =
      (await _messaging?.getNotificationSettings())?.authorizationStatus;
  return mode == AuthorizationStatus.authorized ||
      mode == AuthorizationStatus.provisional;
}

/// Called only after a signed-in user chooses to receive alerts.
Future<bool> enablePushNotifications() async {
  final messaging = _messaging;
  if (messaging == null) return false;
  final id = Supabase.instance.client.auth.currentUser?.id;
  if (id == null) return false;
  try {
    if (!await pushPermissionGranted()) {
      await messaging.requestPermission(alert: true, badge: true, sound: true);
    }
    if (Supabase.instance.client.auth.currentUser?.id != id) return false;
    final ready = await _subscribe(id);
    if (ready) {
      await _storage.delete(key: _promptKey(id));
    }
    return ready;
  } catch (_) {
    if (Supabase.instance.client.auth.currentUser?.id == id)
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
Future<void> disablePushNotifications({bool signingOut = false}) async {
  if (_messaging == null) return;
  final id = Supabase.instance.client.auth.currentUser?.id;
  try {
    await Supabase.instance.client.rpc('unregister_push_device');
  } finally {
    await _clearLocalPush();
    if (!signingOut && id != null) await skipPushOffer(id);
  }
}

/// Saved consent is device- and account-specific.
Future<bool> isPushEnabled() async {
  if (_messaging == null) return false;
  final id = Supabase.instance.client.auth.currentUser?.id;
  if (id == null || await _storage.read(key: 'mosaic.push.user') != id)
    return false;
  final mode =
      (await _messaging!.getNotificationSettings()).authorizationStatus;
  return mode == AuthorizationStatus.authorized ||
      mode == AuthorizationStatus.provisional;
}

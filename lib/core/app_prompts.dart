import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'design.dart';
import 'platform.dart';

bool _visible(BuildContext context) =>
    context.mounted &&
    WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
    ModalRoute.of(context)?.isCurrent == true;

Future<bool> _question(
  BuildContext context,
  String title,
  String message,
  String action,
) async =>
    await showCupertinoDialog<bool>(
      context: context,
      builder: (dialog) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Not now'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

Future<bool> notificationOffer(BuildContext context) => _question(
  context,
  'Allow notifications?',
  'Get alerts for messages, friend requests and room invitations. You can change this anytime in Profile.',
  'Allow',
);

/// The choice is scoped to an account on this installation. Never ask the
/// operating system or register a token before an explicit affirmative tap.
class PushOffer {
  PushOffer({
    required this.shouldAsk,
    required this.ask,
    required this.saveDismissal,
    required this.enable,
  });
  final Future<bool> Function(String) shouldAsk;
  final Future<bool> Function() ask, enable;
  final Future<void> Function(String) saveDismissal;

  Future<bool?> run(String id, bool Function() current) async {
    if (!current() || !await shouldAsk(id) || !current()) return null;
    final granted = await ask();
    if (!current()) return null;
    await saveDismissal(id);
    if (!granted || !current()) return null;
    return enable();
  }
}

bool _offering = false;
String? _settingsAccount;

Future<void> offerNotifications(BuildContext context, String id) async {
  if (_offering || !pushAvailable) return;
  _offering = true;
  bool current() =>
      _visible(context) && Supabase.instance.client.auth.currentUser?.id == id;
  try {
    final outcome = await PushOffer(
      shouldAsk: shouldOfferPush,
      ask: () => notificationOffer(context),
      saveDismissal: skipPushOffer,
      enable: enablePushNotifications,
    ).run(id, current);
    if (outcome != false || !current()) return;
    final allowed = await pushPermissionGranted();
    if (!current() || !context.mounted) return;
    if (allowed) {
      final retry = await _question(
        context,
        'Notifications aren’t connected',
        'Your device allows notifications, but registration did not finish. Check your connection and try again.',
        'Try again',
      );
      if (retry &&
          current() &&
          !await enablePushNotifications() &&
          current() &&
          context.mounted) {
        await notice(
          context,
          'Could not register this device. You can retry in Profile → Notifications.',
        );
      }
    } else {
      final open = await _question(
        context,
        'Notifications are off',
        'If you want alerts, allow notifications for Mosaic in your device settings.',
        'Open settings',
      );
      if (open && current()) {
        _settingsAccount = id;
        if (!await openAppSettings()) _settingsAccount = null;
      }
    }
  } catch (_) {
    // Permission prompts must never trap a user in onboarding.
  } finally {
    _offering = false;
  }
}

Future<void> resumePushOffer(String id) async {
  if (_settingsAccount == null ||
      WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
    return;
  final account = _settingsAccount;
  _settingsAccount = null;
  try {
    if (account == id &&
        await pushPermissionGranted() &&
        Supabase.instance.client.auth.currentUser?.id == id) {
      await enablePushNotifications();
    }
  } catch (_) {
    /* Manual enrollment is still available. */
  }
}

// Only internal Android packages check the version feed. It carries no
// account identifiers. Builds are installed by the Android package installer.
const internalBuild = 7;
const _feed =
    'https://raw.githubusercontent.com/elbertdusk/mosaic-music/refs/heads/setup/mosaic-flutter/releases/android.json';
typedef AndroidRelease = ({int build, String version, Uri link});

AndroidRelease? newerRelease(String source) {
  if (source.length > 1024) return null;
  try {
    final data = jsonDecode(source);
    if (data is! Map || data['package'] != 'app.elbertdusk.mosaic') return null;
    final build = data['build'],
        version = data['version'],
        file = data['driveFileId'];
    if (build is! int ||
        build <= internalBuild ||
        version is! String ||
        !RegExp(r'^\d{1,4}\.\d{1,4}\.\d{1,4}$').hasMatch(version) ||
        file is! String ||
        !RegExp(r'^[a-zA-Z0-9_-]{20,100}$').hasMatch(file))
      return null;
    return (
      build: build,
      version: version,
      link: Uri.https('drive.google.com', '/file/d/$file/view'),
    );
  } on FormatException {
    return null;
  }
}

DateTime? _checked;
int? _offeredBuild;
Future<void> checkForUpdate(BuildContext context) async {
  if (!internalDistribution ||
      !Platform.isAndroid ||
      _offering ||
      !_visible(context))
    return;
  final now = DateTime.now();
  if (_checked != null && now.difference(_checked!) < const Duration(hours: 6))
    return;
  _checked = now;
  final client = http.Client();
  try {
    final request = http.Request('GET', Uri.parse(_feed))
      ..followRedirects = false;
    final response = await client
        .send(request)
        .timeout(const Duration(seconds: 5));
    if (response.statusCode != 200 || (response.contentLength ?? 0) > 1024)
      return;
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 5),
    )) {
      if (bytes.length + chunk.length > 1024) return;
      bytes.addAll(chunk);
    }
    final release = newerRelease(utf8.decode(bytes));
    if (release == null ||
        _offeredBuild == release.build ||
        !context.mounted ||
        !_visible(context) ||
        _offering)
      return;
    _offeredBuild = release.build;
    final open = await _question(
      context,
      'Mosaic ${release.version} is available',
      'Download the update from Google Drive, then confirm installation in Android.',
      'Open Drive',
    );
    if (open && context.mounted) {
      final launched = await launchUrl(
        release.link,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && context.mounted)
        await notice(context, 'Could not open Google Drive.');
    }
  } catch (_) {
    // Feed outages, missing releases and invalid metadata never block launch.
  } finally {
    client.close();
  }
}

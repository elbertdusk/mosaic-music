import 'dart:convert';
import 'package:flutter/services.dart';
import 'google_identity.dart';

const _androidSetup = MethodChannel('app.elbertdusk.mosaic/setup');
const developmentPackage = 'app.elbertdusk.mosaic';
const _project = 'subtle-sublime-519102-r7';

class AndroidIdentity {
  const AndroidIdentity(this.package, this.sha1, this.services);
  final String package, sha1, services;

  static Future<AndroidIdentity?> installed() async {
    try {
      final data = await _androidSetup.invokeMapMethod<String, String>(
        'identity',
      );
      if (data == null ||
          !RegExp(
            r'^(?:[0-9A-F]{2}:){19}[0-9A-F]{2}$',
          ).hasMatch(data['fingerprint'] ?? '')) {
        return null;
      }
      return AndroidIdentity(
        data['package']!,
        data['fingerprint']!,
        data['services']!,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Keep only the public OAuth identifiers needed to compare an Android export.
/// The file is advisory. Only Supabase can verify a Google identity.
class AndroidGoogleExport {
  AndroidGoogleExport._(
    this.web,
    this.android,
    this.certificateFound,
    this.number,
  );
  final Set<String> web, android;
  final bool certificateFound;
  final String number;

  static Future<AndroidGoogleExport?> choose(AndroidIdentity identity) async {
    final bytes = await _androidSetup.invokeMethod<Uint8List>(
      'chooseAndroidConfig',
    );
    if (bytes == null) return null;
    try {
      return parse(bytes, identity);
    } finally {
      try {
        bytes.fillRange(0, bytes.length, 0);
      } on UnsupportedError {
        // Platform views can be read-only. No references are retained.
      }
    }
  }

  static AndroidGoogleExport parse(List<int> data, AndroidIdentity identity) {
    if (data.length > 1048576) {
      throw const SetupProblem('Choose a google-services.json under 1 MB.');
    }
    try {
      final config = jsonDecode(utf8.decode(data)) as Map;
      final info = config['project_info'] as Map;
      if (info['project_id'] != _project) {
        throw const SetupProblem(
          'Different Firebase project. Choose the Mosaic Android file.',
        );
      }
      final number = info['project_number'].toString();
      if (!RegExp(r'^[0-9]{1,24}$').hasMatch(number)) {
        throw const FormatException();
      }
      final entries = (config['client'] as List).whereType<Map>().where(
        (entry) =>
            entry['client_info']?['android_client_info']?['package_name'] ==
            developmentPackage,
      );
      if (identity.package != developmentPackage || entries.isEmpty) {
        throw const SetupProblem(
          'This file does not list the installed Mosaic package.',
        );
      }
      final web = <String>{}, android = <String>{};
      bool found = false;
      for (final entry in entries) {
        for (final client
            in ((entry['oauth_client'] ?? const []) as List).whereType<Map>()) {
          final id = client['client_id'];
          if (id is! String ||
              !validGoogleClient(id) ||
              id.split('-').first != number) {
            continue;
          }
          if (client['client_type'] == 3) web.add(id);
          if (client['client_type'] == 1) {
            android.add(id);
            final app = client['android_info'];
            if (app is Map &&
                app['package_name'] == identity.package &&
                app['certificate_hash'] is String &&
                (app['certificate_hash'] as String)
                        .replaceAll(':', '')
                        .toUpperCase() ==
                    identity.sha1.replaceAll(':', '').toUpperCase()) {
              found = true;
            }
          }
        }
      }
      web.removeAll(android);
      return AndroidGoogleExport._(web, android, found, number);
    } on SetupProblem {
      rethrow;
    } catch (_) {
      throw const SetupProblem(
        'Choose the Android google-services.json from Firebase.',
      );
    }
  }

  String? invalidReason(String id) {
    if (id.isEmpty) return null;
    if (android.contains(id))
      return 'This is an Android ID. Use the Web application ID.';
    if (validGoogleClient(id) && id.split('-').first != number) {
      return 'This ID belongs to a different project.';
    }
    return null;
  }

  String status(String id) {
    final error = invalidReason(id);
    if (error != null) return error;
    if (web.contains(id)) return 'Web client matches this file.';
    if (web.isEmpty) return 'No Web entry in this export. Check Google Cloud.';
    if (web.length > 1)
      return 'Several Web clients. Paste the one used by Supabase.';
    return 'ID unconfirmed. Check the Web client in Google Cloud.';
  }
}

class SetupProblem implements Exception {
  const SetupProblem(this.message);
  final String message;
}

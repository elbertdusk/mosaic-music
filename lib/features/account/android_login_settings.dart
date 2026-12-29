import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import '../../core/android_google_setup.dart';
import '../../core/design.dart';
import '../../core/google_identity.dart';
import '../../core/platform.dart';

/// Local Android setup is available only in unconfigured development builds.
class AndroidLoginSettings extends StatefulWidget {
  const AndroidLoginSettings({super.key});
  @override
  State<AndroidLoginSettings> createState() => _AndroidLoginSettingsState();
}

class _AndroidLoginSettingsState extends State<AndroidLoginSettings> {
  final web = TextEditingController();
  AndroidIdentity? installed;
  AndroidGoogleExport? config;
  bool busy = true, copied = false;
  String? issue;
  String saved = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    installed = await AndroidIdentity.installed();
    try {
      saved = await configuredGoogleWebClient();
    } catch (_) {
      issue = 'Could not load the saved client. Enter the Web ID again.';
    }
    if (!mounted) return;
    web.text = saved;
    setState(() => busy = false);
  }

  @override
  void dispose() {
    web.dispose();
    super.dispose();
  }

  Future<void> inspect() async {
    if (busy || installed == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      busy = true;
      issue = null;
    });
    try {
      final result = await AndroidGoogleExport.choose(installed!);
      if (mounted && result != null) config = result;
    } on SetupProblem catch (error) {
      issue = error.message;
      config = null;
    } catch (_) {
      issue = 'Could not read that file. Choose a local Android Firebase file.';
      config = null;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> apply() async {
    if (busy) return;
    final id = web.text.trim();
    final problem = config?.invalidReason(id);
    if (problem != null || !validGoogleClient(id)) {
      setState(
        () => issue = problem ?? 'Paste the full Web application client ID.',
      );
      return;
    }
    setState(() => busy = true);
    try {
      await saveGoogleWebClient(id);
      if (await configuredGoogleWebClient() != id)
        throw const GoogleSetupRequired();
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted)
        setState(() {
          busy = false;
          issue = 'Could not verify the saved client on this phone.';
        });
    }
  }

  Future<void> copy(AndroidIdentity app) async {
    try {
      await Clipboard.setData(ClipboardData(text: app.sha1));
      if (mounted) setState(() => copied = true);
    } catch (_) {
      if (mounted)
        setState(
          () => issue = 'Clipboard unavailable. Compare the fingerprint below.',
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = installed, file = config;
    final id = web.text.trim();
    return GlassPage(
      title: 'Google sign-in',
      busy: busy,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 48),
        children: [
          const Text('Web client', style: subhead),
          const SizedBox(height: 8),
          const Text(
            'Paste the Web application ID used in Supabase. Keep the Android client in Google Cloud. Never enter a secret.',
            style: caption,
          ),
          const SizedBox(height: 14),
          CupertinoTextField(
            controller: web,
            placeholder: 'Web client ID',
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            enabled: !busy,
            clearButtonMode: OverlayVisibilityMode.editing,
            padding: const EdgeInsets.all(16),
            onChanged: (_) => setState(() {
              issue = null;
            }),
            onSubmitted: (_) => apply(),
          ),
          const SizedBox(height: 10),
          Text(
            saved.isEmpty
                ? 'No ID saved yet.'
                : (saved == id
                      ? 'Using the saved ID.'
                      : 'New ID. Tap Continue to save.'),
            style: caption,
          ),
          if (issue != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(issue!, style: bodyText),
            ),
          const SizedBox(height: 16),
          Pill(label: 'Continue', onPressed: busy ? null : apply),
          const Section('Check this installation'),
          Glass(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (app == null)
                  Text(
                    busy
                        ? 'Reading app details…'
                        : 'Certificate unavailable. Verify the APK with its sender.',
                    style: caption,
                  )
                else ...[
                  Text(app.package, style: bodyText),
                  const SizedBox(height: 10),
                  Text(
                    'Google Play services · ${app.services}',
                    style: caption,
                  ),
                  const SizedBox(height: 16),
                  const Text('Installed SHA-1', style: bodyText),
                  const SizedBox(height: 5),
                  Text(app.sha1, style: caption.copyWith(fontSize: 14)),
                  CupertinoButton(
                    onPressed: () => copy(app),
                    child: Text(copied ? 'SHA-1 copied' : 'Copy SHA-1'),
                  ),
                  const Text(
                    'Compare this with the Android client in the same Google project as the Web ID.',
                    style: caption,
                  ),
                ],
              ],
            ),
          ),
          if (app != null) ...[
            const Section('Check with Firebase'),
            const Text(
              'Optional. Choose the latest Android google-services.json. Mosaic reads it locally without saving the file.',
              style: caption,
            ),
            const SizedBox(height: 14),
            Pill(
              label: 'Check google-services.json',
              primary: false,
              onPressed: busy ? null : inspect,
            ),
            if (file != null) ...[
              const SizedBox(height: 12),
              Text(
                file.certificateFound
                    ? 'Installed SHA-1 matches this file.'
                    : 'SHA-1 missing from this export. Verify the Android client in Google Cloud.',
                style: bodyText,
              ),
              const SizedBox(height: 8),
              Text(file.status(id), style: bodyText),
              if (file.web.length == 1 && !file.web.contains(id))
                CupertinoButton(
                  onPressed: busy
                      ? null
                      : () {
                          web.text = file.web.single;
                          setState(() {
                            issue = null;
                          });
                        },
                  child: const Text(
                    'Use Web ID from file',
                    textAlign: TextAlign.center,
                  ),
                ),
              const SizedBox(height: 12),
              Pill(
                label: 'Save and continue',
                onPressed:
                    busy ||
                        !validGoogleClient(id) ||
                        file.invalidReason(id) != null
                    ? null
                    : apply,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

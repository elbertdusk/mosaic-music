import 'dart:typed_data' show BytesBuilder;
import 'dart:async';
import 'dart:io' show Platform;
import 'android_login_settings.dart';
import 'dart:convert';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../core/data.dart';
import '../../core/orbit.dart';
import '../../core/google_identity.dart';
import 'package:native_liquid_glass/native_liquid_glass.dart' as ng;
import '../../core/design.dart';
import '../media/artist_portrait.dart';
import '../../core/platform.dart';
import '../../core/app_prompts.dart';

class _SetupDialog extends StatefulWidget {
  const _SetupDialog();
  @override
  State<_SetupDialog> createState() => _SetupState();
}

class _SetupState extends State<_SetupDialog> {
  final keyField = TextEditingController();
  bool busy = false, failed = false;
  @override
  void dispose() {
    keyField.dispose();
    super.dispose();
  }

  Future<void> connect() async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final client = await connectDevelopment(keyField.text.trim());
      if (mounted) Navigator.pop(context, client);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: CupertinoAlertDialog(
      title: const Text('Connect to mosaic-dev'),
      content: Column(
        children: [
          const SizedBox(height: 12),
          const Text(
            'Enter the Supabase publishable key for this debug build. It stays in secure storage on this device. Never enter a secret key.',
          ),
          const SizedBox(height: 12),
          CupertinoTextField(
            controller: keyField,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            enabled: !busy,
            placeholder: 'Publishable key',
            onSubmitted: (_) => connect(),
          ),
          if (failed)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text(
                'Check your connection, publishable key and Google-only sign-in settings.',
                style: TextStyle(color: coral),
              ),
            ),
        ],
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          onPressed: busy ? null : connect,
          isDefaultAction: true,
          child: busy ? const GlassSpinner() : const Text('Connect'),
        ),
      ],
    ),
  );
}

Future<SupabaseClient?> requestDevelopmentConnection(BuildContext context) =>
    showCupertinoDialog<SupabaseClient>(
      context: context,
      builder: (_) => const _SetupDialog(),
    );

Future<bool> requestGoogleConfiguration(BuildContext context) async {
  if (!allowDebugSetup) return false;
  if (Platform.isAndroid) {
    return await Navigator.of(context).push<bool>(
          CupertinoPageRoute(
            builder: (_) => const AndroidLoginSettings(),
            fullscreenDialog: true,
          ),
        ) ??
        false;
  }
  return await showCupertinoDialog<bool>(
        context: context,
        builder: (_) => const _GoogleSetup(),
      ) ??
      false;
}

class _GoogleSetup extends StatefulWidget {
  const _GoogleSetup();
  @override
  State<_GoogleSetup> createState() => _GoogleSetupState();
}

class _GoogleSetupState extends State<_GoogleSetup> {
  final controller = TextEditingController();
  bool busy = false;
  String? issue;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> apply() async {
    if (busy) return;
    final text = controller.text.trim();
    if (!validGoogleClient(text)) {
      setState(
        () => issue =
            'Use the Web client ID ending in .apps.googleusercontent.com.',
      );
      return;
    }
    setState(() => busy = true);
    try {
      await saveGoogleWebClient(text);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          issue = 'Could not save this setting on the device.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => CupertinoAlertDialog(
    title: const Text('Connect Google'),
    content: Column(
      children: [
        const SizedBox(height: 10),
        const Text(
          'Use the Web client ID from Google Auth Platform for this debug build. Never enter a client secret.',
        ),
        const SizedBox(height: 12),
        CupertinoTextField(
          controller: controller,
          placeholder: 'Web client ID',
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          enabled: !busy,
          onSubmitted: (_) => apply(),
        ),
        if (issue != null) Text(issue!, style: const TextStyle(color: coral)),
      ],
    ),
    actions: [
      CupertinoDialogAction(
        onPressed: busy ? null : () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      CupertinoDialogAction(
        onPressed: busy ? null : apply,
        isDefaultAction: true,
        child: const Text('Continue'),
      ),
    ],
  );
}

class Welcome extends StatelessWidget {
  const Welcome({
    super.key,
    required this.onSignIn,
    required this.pending,
    this.issue,
    this.onConfigure,
    this.onSavedAccount,
  });
  final VoidCallback? onConfigure, onSavedAccount;
  final VoidCallback onSignIn;
  final bool pending;
  final String? issue;
  @override
  Widget build(BuildContext context) => SafeArea(
    child: LayoutBuilder(
      builder: (context, b) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          sideInset(context),
          98,
          sideInset(context),
          24,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (b.maxHeight - 122).clamp(0.0, double.infinity),
          ),
          child: IntrinsicHeight(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Spacer(),
                SoundOrbit(height: (b.maxHeight * .38).clamp(150.0, 320.0)),
                const SizedBox(height: 32),
                Text(
                  'Welcome to Mosaic.',
                  style: heading.copyWith(fontSize: b.maxWidth < 370 ? 30 : 34),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Everything you love, together.',
                  textAlign: TextAlign.center,
                  style: caption,
                ),
                const SizedBox(height: 36),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (issue != null) ...[
                        Text(
                          issue!,
                          textAlign: TextAlign.center,
                          style: caption,
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (pending)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: Column(
                            children: [
                              GlassSpinner(),
                              SizedBox(height: 12),
                              Text('Finishing sign-in…', style: caption),
                            ],
                          ),
                        )
                      else
                        Press(
                          onTap: onSignIn,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFFFFF),
                              borderRadius: BorderRadius.circular(42),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 16,
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  SvgPicture.asset(
                                    'assets/brand/google.svg',
                                    height: 22,
                                    width: 22,
                                    excludeFromSemantics: true,
                                  ),
                                  const SizedBox(width: 12),
                                  const Flexible(
                                    child: Text(
                                      'Continue with Google',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w500,
                                        color: Color(0xFF1F1F1F),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (onSavedAccount != null && issue != null && !pending)
                        CupertinoButton(
                          onPressed: onSavedAccount,
                          child: const Text(
                            'Use a saved Google account',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      if (onConfigure != null &&
                          !pending &&
                          (issue != null || Platform.isAndroid))
                        CupertinoButton(
                          onPressed: onConfigure,
                          child: const Text('Google sign-in settings'),
                        ),
                      const SizedBox(height: 16),
                      const Text(
                        'Better Together.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          color: dim,
                          fontWeight: FontWeight.w500,
                          letterSpacing: .2,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

bool validHandle(String value) => RegExp(r'^[a-z0-9_]{3,24}$').hasMatch(value);

class Onboarding extends StatefulWidget {
  const Onboarding({super.key, required this.onFinish});
  final Future<void> Function() onFinish;
  @override
  State<Onboarding> createState() => _OnboardingState();
}

class _OnboardingState extends State<Onboarding> {
  static const vault = FlutterSecureStorage();
  final name = TextEditingController(),
      handle = TextEditingController(),
      search = TextEditingController();
  final chosen = <String, String>{};
  final owner = me;
  String get key => 'onboarding.$owner';
  int step = 0;
  bool saving = false, loading = true, checking = false;
  String? avatar, feedback;
  bool? available;
  DateTime? birthday;
  Timer? debounce;
  List<RowData> artists = [];
  String? get photo {
    final raw = db.auth.currentUser?.userMetadata?['avatar_url'];
    if (raw is! String) return null;
    final uri = Uri.tryParse(raw);
    return uri != null &&
            uri.scheme == 'https' &&
            uri.userInfo.isEmpty &&
            !uri.hasPort &&
            uri.host.endsWith('.googleusercontent.com')
        ? raw
        : null;
  }

  @override
  void initState() {
    super.initState();
    restore();
  }

  Future<void> restore() async {
    final user = db.auth.currentUser!;
    try {
      final draft = jsonDecode(await vault.read(key: key) ?? '{}') as Map;
      if (!mounted) return;
      name.text = (draft['name'] ?? user.userMetadata?['full_name'] ?? '')
          .toString();
      handle.text = draft['username'] ?? '';
      avatar = draft['avatar'];
      birthday = DateTime.tryParse(draft['birthday'] ?? '');
      chosen.addAll(Map<String, String>.from(draft['artists'] ?? {}));
      step = (draft['step'] as int? ?? 0).clamp(0, 5);
      if (step == 1) checkHandle(handle.text);
    } catch (_) {
      if (mounted) {
        feedback = 'Your saved step is unavailable. Please continue below.';
      }
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> save(int next) async {
    await vault.write(
      key: key,
      value: jsonEncode({
        'name': name.text.trim(),
        'username': handle.text,
        'birthday': birthday?.toIso8601String(),
        'avatar': avatar,
        'artists': chosen,
        'step': next,
      }),
    );
    if (!mounted) return;
    setState(() {
      step = next;
      feedback = null;
    });
    if (next == 1) checkHandle(handle.text);
  }

  @override
  void dispose() {
    debounce?.cancel();
    name.dispose();
    handle.dispose();
    search.dispose();
    super.dispose();
  }

  void checkHandle(String value) {
    debounce?.cancel();
    setState(() {
      available = null;
      checking = validHandle(value);
      feedback = null;
    });
    if (!checking) return;
    debounce = Timer(const Duration(milliseconds: 400), () async {
      try {
        final ok = await db.rpc(
          'username_available',
          params: {'p_username': value},
        );
        if (mounted && handle.text == value) {
          setState(() {
            available = ok == true;
            checking = false;
          });
        }
      } catch (_) {
        if (mounted && step == 1 && handle.text == value) {
          setState(() {
            checking = false;
            feedback = 'Couldn’t check that name. Try again.';
          });
        }
      }
    });
  }

  Future<void> choosePhoto(bool google) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      Uint8List bytes;
      String mime;
      if (google) {
        final client = http.Client();
        try {
          final response = await client
              .send(
                http.Request('GET', Uri.parse(photo!))..followRedirects = false,
              )
              .timeout(const Duration(seconds: 10));
          if (response.statusCode != 200) throw StateError('Unavailable');
          mime = response.headers['content-type']?.split(';').first ?? '';
          final photoBytes = BytesBuilder(copy: false);
          await for (final chunk in response.stream.timeout(
            const Duration(seconds: 10),
          )) {
            if (photoBytes.length + chunk.length > 5242880) {
              throw StateError('Invalid photo');
            }
            photoBytes.add(chunk);
          }
          bytes = photoBytes.takeBytes();
        } finally {
          client.close();
        }
      } else {
        final file = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxHeight: 720,
          maxWidth: 720,
          imageQuality: 87,
          requestFullMetadata: false,
        );
        if (file == null) return;
        if (await file.length() > 5242880) throw StateError('Invalid photo');
        bytes = await file.readAsBytes();
        mime = bytes.length > 8 && bytes[0] == 137
            ? 'image/png'
            : bytes.length > 12 && bytes[0] == 82
            ? 'image/webp'
            : 'image/jpeg';
      }
      if (bytes.isEmpty ||
          bytes.length > 5242880 ||
          !['image/jpeg', 'image/png', 'image/webp'].contains(mime)) {
        throw StateError('Invalid photo');
      }
      final path = '$owner/${const Uuid().v4()}';
      await db.storage
          .from('avatars')
          .uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(contentType: mime),
          );
      if (mounted) {
        setState(() => avatar = path);
        await save(step);
      }
    } catch (_) {
      if (mounted) {
        await notice(context, 'Choose a JPEG, PNG or WebP photo under 5 MB.');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void findArtists(String value) {
    debounce?.cancel();
    setState(() {
      artists = [];
      feedback = null;
      checking = value.trim().length >= 2;
    });
    if (!checking) return;
    debounce = Timer(const Duration(milliseconds: 500), () async {
      try {
        final data = await db.functions.invoke(
          'mosaic-media',
          body: {'provider': 'audius', 'kind': 'artist', 'query': value.trim()},
        );
        if (mounted && value == search.text) {
          setState(() {
            artists = rows(data.data['items']);
            checking = false;
            if (artists.isEmpty) feedback = 'No artists found.';
          });
        }
      } catch (_) {
        if (mounted) {
          setState(() {
            checking = false;
            feedback = 'Artist search is unavailable. You can skip this step.';
          });
        }
      }
    });
  }

  Future<void> next() async {
    if (saving) return;
    FocusScope.of(context).unfocus();
    setState(() => saving = true);
    try {
      if (step < 5) {
        await save(step + 1);
        return;
      }
      await db.rpc(
        'finish_onboarding',
        params: {
          'p_name': name.text.trim(),
          'p_username': handle.text,
          'p_birthday': birthday!.toIso8601String().split('T').first,
          'p_avatar': avatar,
          'p_artists': chosen.keys.toList(),
        },
      );
      try {
        await vault.delete(key: key);
      } catch (_) {}
      if (mounted) await offerNotifications(context, owner);
      if (mounted) await widget.onFinish();
    } on PostgrestException catch (e) {
      if (!mounted) return;
      if (e.code == '23505') {
        await save(1);
        if (mounted) setState(() => feedback = 'That username is now taken.');
      } else {
        await notice(context, friendly(e));
      }
    } catch (e) {
      if (mounted) await notice(context, friendly(e));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: GlassSpinner());
    final who = name.text.trim().split(' ').first;
    final title = [
      "Let's get to know you.",
      'Nice to meet you, $who.',
      "When’s your birthday?",
      'Put a face to your name.',
      'What sounds like you?',
      "You're all set, $who.",
    ][step];
    final description = [
      'What should we call you?',
      'Give your friends a way to find you.',
      'Your birthday stays private.',
      'Choose a photo or come back later.',
      'Search for artists you love.',
      'Your space is ready.',
    ][step];
    final allow = switch (step) {
      0 => name.text.trim().isNotEmpty,
      1 => available == true,
      2 => birthday != null,
      _ => true,
    };
    return SafeArea(
      child: ListView(
        key: ValueKey('step-$step'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(
          sideInset(context),
          102,
          sideInset(context),
          36,
        ),
        children: [
          Row(
            children: [
              if (step > 0)
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: saving ? null : () => save(step - 1),
                  child: const Icon(CupertinoIcons.back),
                ),
              Expanded(child: GlassProgress((step + 1) / 6)),
              const SizedBox(width: 16),
              Text('${step + 1} / 6', style: caption),
            ],
          ),
          const SizedBox(height: 30),
          Glass(
            radius: 30,
            tint: const Color(0x35132854),
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: heading.copyWith(fontSize: 30)),
                const SizedBox(height: 10),
                Text(description, style: caption),
                const SizedBox(height: 34),
                if (step == 0)
                  Field(
                    name,
                    'Your name',
                    maxLength: 64,
                    onChanged: (_) => setState(() {}),
                  ),
                if (step == 1) ...[
                  Field(
                    handle,
                    'username',
                    maxLength: 24,
                    onChanged: checkHandle,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    checking
                        ? 'Checking…'
                        : available == true
                        ? 'Available'
                        : available == false
                        ? 'Already taken'
                        : '3–24 lowercase letters, numbers or underscores.',
                    style: caption.copyWith(
                      color: available == true ? mint : dim,
                    ),
                  ),
                ],
                if (step == 2) ...[
                  SizedBox(
                    height: 210,
                    child: nativeGlass
                        ? ng.LiquidGlassDatePicker(
                            initialDate: birthday ?? DateTime(2000),
                            minimumDate: DateTime(1900),
                            maximumDate: DateTime.now(),
                            mode: ng.LiquidGlassDatePickerMode.date,
                            style: ng.LiquidGlassDatePickerStyle.wheels,
                            onDateChanged: (value) =>
                                setState(() => birthday = value),
                          )
                        : CupertinoDatePicker(
                            mode: CupertinoDatePickerMode.date,
                            initialDateTime: birthday ?? DateTime(2000),
                            minimumDate: DateTime(1900),
                            maximumDate: DateTime.now(),
                            onDateTimeChanged: (date) =>
                                setState(() => birthday = date),
                          ),
                  ),
                  if (birthday == null)
                    CupertinoButton(
                      onPressed: () =>
                          setState(() => birthday = DateTime(2000)),
                      child: const Text('Use January 1, 2000'),
                    ),
                ],
                if (step == 3) ...[
                  Center(child: Avatar(who, path: avatar, size: 116)),
                  const SizedBox(height: 18),
                  if (photo != null)
                    CupertinoButton(
                      onPressed: saving ? null : () => choosePhoto(true),
                      child: const Text('Use Google photo'),
                    ),
                  Pill(
                    label: 'Choose from library',
                    primary: false,
                    onPressed: saving ? null : () => choosePhoto(false),
                  ),
                ],
                if (step == 4) ...[
                  Field(search, 'Search artists', onChanged: findArtists),
                  if (checking) const GlassSpinner(),
                  Wrap(
                    children: [
                      for (final artist in chosen.entries)
                        CupertinoButton(
                          onPressed: () =>
                              setState(() => chosen.remove(artist.key)),
                          child: Text('${artist.value} ×'),
                        ),
                    ],
                  ),
                  for (final item in artists)
                    LineItem(
                      item['name'],
                      leading: ArtistPortrait(item),
                      detail: '@${item['handle']}',
                      trailing: Icon(
                        chosen.containsKey(item['id'])
                            ? CupertinoIcons.checkmark_circle_fill
                            : CupertinoIcons.add_circled,
                        color: cyan,
                      ),
                      onTap: () => setState(() {
                        if (chosen.containsKey(item['id'])) {
                          chosen.remove(item['id']);
                        } else if (chosen.length < 50) {
                          chosen[item['id']] = item['name'];
                        }
                      }),
                    ),
                ],
                if (step == 5)
                  Center(child: Avatar(who, path: avatar, size: 104)),
                if (feedback != null) Text(feedback!, style: caption),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Pill(
            label: saving
                ? 'Please wait…'
                : step == 5
                ? 'Enter Mosaic'
                : step == 3 && avatar == null
                ? 'Maybe later'
                : step == 4 && chosen.isEmpty
                ? 'Skip for now'
                : 'Continue',
            onPressed: !allow || saving ? null : next,
          ),
          if (step == 0)
            CupertinoButton(
              onPressed: () async {
                await db.auth.signOut(scope: SignOutScope.local);
                await clearGoogleSelection();
              },
              child: const Text('Switch accounts', style: caption),
            ),
        ],
      ),
    );
  }
}

import 'dart:typed_data' show BytesBuilder;
import 'dart:async';
import 'dart:convert';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../core/data.dart';
import '../../core/design.dart';
import '../../core/platform.dart';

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
          child: busy
              ? const CupertinoActivityIndicator()
              : const Text('Connect'),
        ),
      ],
    ),
  );
}

class Welcome extends StatelessWidget {
  const Welcome({super.key, required this.ready, required this.onConnect});
  final ValueChanged<SupabaseClient> onConnect;
  final bool ready;
  @override
  Widget build(BuildContext context) => SafeArea(
    child: LayoutBuilder(
      builder: (context, b) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 120, 28, 34),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (b.maxHeight - 154).clamp(0.0, double.infinity),
          ),
          child: IntrinsicHeight(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Spacer(),
                const Text(
                  'Welcome to Mosaic.',
                  style: heading,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Everything you love, together.',
                  textAlign: TextAlign.center,
                  style: caption,
                ),
                const Spacer(),
                Pill(
                  label: 'Continue with Google',
                  onPressed: () => attempt(context, () async {
                    if (!ready) {
                      if (!allowDebugSetup) {
                        await notice(
                          context,
                          'The sign-in configuration is unavailable. Contact the developer.',
                        );
                        return;
                      }
                      final client = await showCupertinoDialog<SupabaseClient>(
                        context: context,
                        builder: (_) => const _SetupDialog(),
                      );
                      if (!context.mounted || client == null) return;
                      onConnect(client);
                    }
                    if (!await signInWithGoogle()) {
                      throw StateError('Sign-in unavailable');
                    }
                  }),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Better Together.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: dim),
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
    if (loading) return const Center(child: CupertinoActivityIndicator());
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
      'Find artists you love on Audius.',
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
        padding: const EdgeInsets.fromLTRB(26, 110, 26, 36),
        children: [
          Row(
            children: [
              if (step > 0)
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: saving ? null : () => save(step - 1),
                  child: const Icon(CupertinoIcons.back),
                ),
              const Spacer(),
              Text('${step + 1} / 6', style: caption),
            ],
          ),
          const SizedBox(height: 30),
          Text(title, style: heading),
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
            Field(handle, 'username', maxLength: 24, onChanged: checkHandle),
            const SizedBox(height: 10),
            Text(
              checking
                  ? 'Checking…'
                  : available == true
                  ? 'Available'
                  : available == false
                  ? 'Already taken'
                  : '3–24 lowercase letters, numbers or underscores.',
              style: caption.copyWith(color: available == true ? mint : dim),
            ),
          ],
          if (step == 2) ...[
            SizedBox(
              height: 210,
              child: CupertinoDatePicker(
                mode: CupertinoDatePickerMode.date,
                initialDateTime: birthday ?? DateTime(2000),
                minimumDate: DateTime(1900),
                maximumDate: DateTime.now(),
                onDateTimeChanged: (date) => setState(() => birthday = date),
              ),
            ),
            if (birthday == null)
              CupertinoButton(
                onPressed: () => setState(() => birthday = DateTime(2000)),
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
            if (checking) const CupertinoActivityIndicator(),
            Wrap(
              children: [
                for (final artist in chosen.entries)
                  CupertinoButton(
                    onPressed: () => setState(() => chosen.remove(artist.key)),
                    child: Text('${artist.value} ×'),
                  ),
              ],
            ),
            for (final item in artists)
              LineItem(
                item['name'],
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
          if (step == 5) Center(child: Avatar(who, path: avatar, size: 104)),
          if (feedback != null) Text(feedback!, style: caption),
          const SizedBox(height: 38),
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
              onPressed: () => db.auth.signOut(scope: SignOutScope.local),
              child: const Text('Switch accounts', style: caption),
            ),
        ],
      ),
    );
  }
}

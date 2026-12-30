import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show FileOptions, SignOutScope;
import 'package:uuid/uuid.dart';

import '../../core/data.dart';
import '../../core/orbit.dart';
import 'package:native_liquid_glass/native_liquid_glass.dart' as ng;
import '../../core/design.dart';
import '../../core/platform.dart';

part 'preferences.dart';
part 'safety.dart';
part 'reviews.dart';

class ProfileTab extends StatelessWidget {
  const ProfileTab({
    super.key,
    required this.account,
    required this.onLogout,
    required this.onRefresh,
  });
  final Account account;
  final Future<void> Function() onLogout, onRefresh;

  @override
  Widget build(BuildContext context) {
    void show(Widget page) => Navigator.of(
      context,
    ).push<void>(CupertinoPageRoute(builder: (_) => page));
    Widget link(IconData icon, String title, Widget page) => LineItem(
      title,
      leading: Icon(icon, color: cyan, size: 21),
      onTap: () => show(page),
    );
    return ListView(
      padding: screenInsets(context),
      children: [
        const Text('Profile', style: heading),
        const SizedBox(height: 24),
        Press(
          label: 'Edit profile',
          onTap: () => show(_Editor(account, onRefresh)),
          child: Row(
            children: [
              Glass(
                radius: 46,
                padding: const EdgeInsets.all(4),
                child: Avatar(account.name, path: account.avatar, size: 72),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      account.name,
                      style: subhead.copyWith(fontSize: 24),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '@${account.handle}',
                      style: caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Glass(
                radius: 24,
                padding: const EdgeInsets.all(12),
                child: const Icon(CupertinoIcons.pencil, size: 21, color: snow),
              ),
            ],
          ),
        ),
        const Section('Preferences'),
        _Group([
          link(
            CupertinoIcons.paintbrush_fill,
            'Appearance',
            const AppearancePage(),
          ),
          link(
            CupertinoIcons.lock_fill,
            'Privacy',
            const _Preferences(_Panel.privacy),
          ),
          link(
            CupertinoIcons.bubble_left_bubble_right_fill,
            'Messaging',
            const _Preferences(_Panel.messaging),
          ),
          link(
            CupertinoIcons.bell_fill,
            'Notifications',
            const _Preferences(_Panel.notifications),
          ),
        ]),
        const Section('Account'),
        _Group([
          link(
            CupertinoIcons.device_phone_portrait,
            'Devices and security',
            const _Safety(_View.devices),
          ),
          link(
            CupertinoIcons.hand_raised_fill,
            'Blocked people',
            const _Safety(_View.blocked),
          ),
          link(
            CupertinoIcons.shield_fill,
            'Reports and appeals',
            const _Safety(_View.moderation),
          ),
          Consumer(
            builder: (_, ref, _) =>
                ref.watch(reviewAccessProvider).asData?.value == true
                ? link(
                    CupertinoIcons.shield_fill,
                    'Safety review',
                    const _ReviewQueue(),
                  )
                : const SizedBox.shrink(),
          ),
        ]),
        const SizedBox(height: 18),
        CupertinoButton(
          onPressed: () async {
            if (await confirm(
                  context,
                  'Sign out on this device?',
                  'Sign out',
                ) &&
                context.mounted) {
              await attempt(context, onLogout);
            }
          },
          child: const Text('Sign out', style: TextStyle(color: coral)),
        ),
      ],
    );
  }
}

class _Screen extends StatelessWidget {
  const _Screen(this.title, this.children, {this.busy = false});
  final String title;
  final List<Widget> children;
  final bool busy;
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: GlassPage(
      title: title,
      busy: busy,
      child: SafeArea(
        child: AbsorbPointer(
          absorbing: busy,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 54),
            children: children,
          ),
        ),
      ),
    ),
  );
}

class _Group extends StatelessWidget {
  const _Group(this.children);
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Glass(
    radius: 24,
    blur: 12,
    tint: const Color(0x191f2a34),
    shadow: false,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Column(
      children: [
        for (int i = 0; i < children.length; i++) ...[
          if (i > 0) Container(height: 0.5, color: edge),
          children[i],
        ],
      ],
    ),
  );
}

Future<String?> _choose(
  BuildContext context,
  String title,
  Map<String, String> choices, {
  String? current,
}) => glassActions(context, choices, title: title, current: current);

class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});
  static const palette = [
    ('Ocean', auroraBlue),
    ('Aurora', cyan),
    ('Mint', auroraMint),
    ('Rose', auroraRose),
    ('Iris', Color(0xFF9A85FF)),
    ('Sunset', Color(0xFFFFAC6B)),
  ];
  @override
  Widget build(BuildContext context) => _Screen('Appearance', [
    const Glass(child: SoundOrbit()),
    const Section('Background light'),
    const Text(
      'Choose the color behind the glass. This setting stays on this device.',
      style: caption,
    ),
    const SizedBox(height: 18),
    ValueListenableBuilder<Color>(
      valueListenable: atmosphereColor,
      builder: (_, current, _) => Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final option in palette)
            Semantics(
              selected: current == option.$2,
              child: Press(
                label: option.$1,
                onTap: () => saveAppearance(context, color: option.$2),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: option.$2,
                    border: Border.all(
                      color: current == option.$2 ? snow : edge,
                      width: 2,
                    ),
                  ),
                  child: current == option.$2
                      ? const Icon(CupertinoIcons.checkmark_alt, color: ink)
                      : const SizedBox.square(dimension: 48),
                ),
              ),
            ),
          if (nativeGlass)
            ng.LiquidGlassColorPicker(
              selectedColor: current,
              supportsAlpha: false,
              title: 'Background light',
              onColorChanged: (c) => saveAppearance(context, color: c),
              size: 48,
            ),
        ],
      ),
    ),
    const SizedBox(height: 22),
    ValueListenableBuilder<bool>(
      valueListenable: stillGlass,
      builder: (_, still, _) => LineItem(
        'Still background',
        detail: MediaQuery.disableAnimationsOf(context)
            ? 'Reduce Motion is enabled by your system.'
            : 'Pause the moving lights.',
        trailing: GlassToggle(
          value: still || MediaQuery.disableAnimationsOf(context),
          onChanged: MediaQuery.disableAnimationsOf(context)
              ? null
              : (v) => saveAppearance(context, still: v),
        ),
      ),
    ),
    Pill(
      label: 'Restore default look',
      primary: false,
      onPressed: () => saveAppearance(context, color: auroraBlue, still: false),
    ),
  ]);
}

class _Editor extends StatefulWidget {
  const _Editor(this.account, this.onRefresh);
  final Account account;
  final Future<void> Function() onRefresh;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final name = TextEditingController(text: widget.account.name);
  late final handle = TextEditingController(text: widget.account.handle);
  Uint8List? image;
  bool saving = false, remove = false;

  @override
  void dispose() {
    name.dispose();
    handle.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    final source = await _choose(context, 'Profile photo', {
      'gallery': 'Choose from library',
      'camera': 'Take a photo',
      if (image != null || widget.account.avatar != null)
        'remove': 'Remove photo',
    });
    if (source == null || !mounted) return;
    if (source == 'remove') {
      setState(() {
        image = null;
        remove = true;
      });
      return;
    }
    final file = await ImagePicker().pickImage(
      source: source == 'camera' ? ImageSource.camera : ImageSource.gallery,
      requestFullMetadata: false,
      maxWidth: 768,
      maxHeight: 768,
    );
    if (file == null || !mounted) return;
    if (await file.length() > 5242880) {
      if (mounted) await notice(context, 'Choose a smaller photo, up to 5 MB.');
      return;
    }
    // Strip camera metadata and avoid trusting a filename or provider MIME type.
    final codec = await ui.instantiateImageCodec(
      await file.readAsBytes(),
      targetWidth: 768,
      allowUpscaling: false,
    );
    try {
      final frame = await codec.getNextFrame();
      try {
        final png = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (!mounted) return;
        if (png == null || png.lengthInBytes > 5242880) {
          await notice(context, 'Choose a smaller photo, up to 5 MB.');
          return;
        }
        setState(() {
          image = png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
          remove = false;
        });
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Future<void> save() async {
    final username = handle.text.trim().toLowerCase();
    final display = name.text.trim();
    if (display.isEmpty || !RegExp(r'^[a-z0-9_]{3,24}$').hasMatch(username)) {
      return notice(
        context,
        'Enter a name and a username with 3–24 letters, numbers or underscores.',
      );
    }
    setState(() => saving = true);
    try {
      final account = widget.account;
      if (account.id != me) return;
      if (username != account.handle &&
          await db.rpc(
                'username_available',
                params: {'p_username': username},
              ) !=
              true) {
        if (mounted) await notice(context, 'That username is unavailable.');
        return;
      }
      final changes = <String, dynamic>{
        'display_name': display,
        'username': username,
        if (remove) 'avatar_path': null,
      };
      final bytes = image;
      if (bytes != null) {
        final path = '${account.id}/${const Uuid().v4()}.png';
        await db.storage
            .from('avatars')
            .uploadBinary(
              path,
              bytes,
              fileOptions: const FileOptions(contentType: 'image/png'),
            );
        changes['avatar_path'] = path;
      }
      await db
          .from('profiles')
          .update(changes)
          .eq('id', account.id)
          .select('id')
          .single();
      await widget.onRefresh();
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => _Screen('Edit profile', [
    Center(
      child: image != null
          ? ClipOval(
              child: Image.memory(
                image!,
                width: 96,
                height: 96,
                fit: BoxFit.cover,
              ),
            )
          : Avatar(
              widget.account.name,
              path: remove ? null : widget.account.avatar,
              size: 96,
            ),
    ),
    CupertinoButton(
      onPressed: () => attempt(context, pick),
      child: const Text('Change photo'),
    ),
    const Section('Display name'),
    Field(name, 'Your name', maxLength: 64),
    const Section('Username'),
    Field(handle, 'Username', maxLength: 24),
    const SizedBox(height: 12),
    const Text(
      'Friends can find you with your username. Your birthday stays private.',
      style: caption,
    ),
    const SizedBox(height: 24),
    Pill(
      label: 'Save changes',
      onPressed: saving ? null : () => attempt(context, save),
    ),
  ], busy: saving);
}

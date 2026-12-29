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
      padding: EdgeInsets.fromLTRB(
        22,
        MediaQuery.paddingOf(context).top + 84,
        22,
        170,
      ),
      children: [
        const Text('Profile', style: heading),
        const SizedBox(height: 24),
        Glass(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
          child: Column(
            children: [
              Avatar(account.name, path: account.avatar, size: 90),
              const SizedBox(height: 15),
              Text(account.name, style: subhead, textAlign: TextAlign.center),
              const SizedBox(height: 4),
              Text('@${account.handle}', style: caption),
              const SizedBox(height: 18),
              Pill(
                label: 'Edit profile',
                icon: CupertinoIcons.pencil,
                onPressed: () => show(_Editor(account, onRefresh)),
              ),
            ],
          ),
        ),
        const Section('Preferences'),
        _Group([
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
                ref.watch(_reviewAccess).asData?.value == true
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
    child: CupertinoPageScaffold(
      backgroundColor: ink,
      navigationBar: CupertinoNavigationBar(
        middle: Text(title),
        backgroundColor: ink,
        trailing: busy ? const CupertinoActivityIndicator() : null,
      ),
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
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    decoration: BoxDecoration(
      color: panel,
      borderRadius: BorderRadius.circular(22),
    ),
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
}) => showCupertinoModalPopup<String>(
  context: context,
  builder: (sheet) => CupertinoActionSheet(
    title: Text(title),
    actions: [
      for (final option in choices.entries)
        CupertinoActionSheetAction(
          isDefaultAction: option.key == current,
          onPressed: () => Navigator.pop(sheet, option.key),
          child: Text(option.value),
        ),
    ],
    cancelButton: CupertinoActionSheetAction(
      onPressed: () => Navigator.pop(sheet),
      child: const Text('Cancel'),
    ),
  ),
);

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

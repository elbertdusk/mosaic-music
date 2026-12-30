import 'dart:math' as math;
import 'package:flutter/physics.dart' as physics;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import 'package:native_liquid_glass/native_liquid_glass.dart' as ng;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:ui' show ImageFilter;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

part 'liquid.dart';
part 'controls.dart';

const cyan = Color(0xFF00D4FF),
    ocean = Color(0xFF008CFF),
    ink = Color(0xFF050508),
    snow = Color(0xFFF5F5F7),
    dim = Color(0xFFC1CDDF),
    mint = Color(0xFF30D158),
    coral = Color(0xFFFF453A),
    panel = Color(0xFF152038);
Color bubbleColor(String? theme, bool mine) => switch (theme) {
  'aurora' => mine ? const Color(0xFF00506A) : const Color(0xFF122C38),
  'midnight' => mine ? const Color(0xFF303058) : const Color(0xFF191929),
  _ => mine ? const Color(0xFF08496B) : panel,
};

BoxDecoration messageSurface(String? theme, bool mine) {
  final tone = bubbleColor(theme, mine);
  return BoxDecoration(
    borderRadius: BorderRadius.only(
      topLeft: const Radius.circular(21),
      topRight: const Radius.circular(21),
      bottomLeft: Radius.circular(mine ? 21 : 7),
      bottomRight: Radius.circular(mine ? 7 : 21),
    ),
    border: Border.all(color: edge, width: .7),
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color.lerp(tone, mine ? cyan : snow, .075)!, tone],
    ),
  );
}

const edge = Color(0x22FFFFFF);
const heading = TextStyle(
  color: snow,
  fontSize: 34,
  letterSpacing: -1.4,
  fontWeight: FontWeight.w800,
  height: 1.11,
);
const caption = TextStyle(color: dim, fontSize: 15, height: 1.34);
const subhead = TextStyle(
  fontWeight: FontWeight.w600,
  fontSize: 21,
  letterSpacing: -.55,
  color: snow,
);
const bodyText = TextStyle(color: snow, fontSize: 17, height: 1.25);

Future<void> notice(BuildContext context, String message) =>
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            isDefaultAction: true,
            child: const Text('OK'),
          ),
        ],
      ),
    );
Future<bool> confirm(BuildContext context, String title, String action) async =>
    await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
String friendly(Object error) {
  if (error is PostgrestException) {
    return switch (error.code) {
      '23505' => 'That already exists. Try another choice.',
      '42501' =>
        'This action is unavailable. Check your permissions or sign in again.',
      '23514' =>
        error.message == 'room_full'
            ? 'This room is full.'
            : 'Check the limits or try again in a moment.',
      _ => 'We couldn’t complete this. Refresh and try again.',
    };
  }
  if (error is AuthException) {
    return 'Sign-in did not finish. Please try again.';
  }
  return 'We couldn’t connect. Please try again.';
}

Future<void> attempt(BuildContext context, Future<void> Function() fn) async {
  try {
    await fn();
  } catch (e) {
    if (context.mounted) await notice(context, friendly(e));
  }
}

class Section extends StatelessWidget {
  const Section(this.title, {super.key, this.action, this.onTap});
  final String title;
  final String? action;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 12),
    child: Row(
      children: [
        Expanded(child: Text(title, style: subhead)),
        if (action != null)
          CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: onTap,
            child: Text(action!, style: const TextStyle(fontSize: 15)),
          ),
      ],
    ),
  );
}

class Field extends StatelessWidget {
  const Field(
    this.controller,
    this.hint, {
    super.key,
    this.onChanged,
    this.onSubmit,
    this.maxLength,
    this.type,
    this.autofocus = false,
    this.prefix,
  });
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged, onSubmit;
  final int? maxLength;
  final TextInputType? type;
  final bool autofocus;
  final Widget? prefix;
  @override
  Widget build(BuildContext context) => Semantics(
    label: hint,
    child: Glass(
      radius: 23,
      blur: 14,
      tint: const Color(0x40121C38),
      shadow: false,
      child: CupertinoTextField(
        controller: controller,
        placeholder: hint,
        style: bodyText,
        placeholderStyle: caption,
        keyboardType: type,
        maxLength: maxLength,
        autofocus: autofocus,
        prefix: prefix,
        clearButtonMode: OverlayVisibilityMode.editing,
        onChanged: onChanged,
        onSubmitted: onSubmit,
        autocorrect: false,
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 16),
        decoration: const BoxDecoration(color: Color(0x2A051326)),
      ),
    ),
  );
}

class Avatar extends StatefulWidget {
  const Avatar(this.name, {super.key, this.path, this.size = 44});
  final String name;
  final String? path;
  final double size;
  @override
  State<Avatar> createState() => _AvatarState();
}

class _AvatarState extends State<Avatar> {
  Future<Uint8List>? photo;
  void load() {
    final path = widget.path;
    photo = path == null
        ? null
        : Supabase.instance.client.storage.from('avatars').download(path);
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(Avatar old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) load();
  }

  @override
  Widget build(BuildContext context) {
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            widget.name.hashCode.isEven
                ? const Color(0xFF225981)
                : const Color(0xFF584384),
            const Color(0xFF112944),
          ],
        ),
        border: Border.all(color: const Color(0x55FFFFFF)),
      ),
      child: Center(
        child: Text(
          widget.name.isEmpty
              ? '•'
              : widget.name.characters.first.toUpperCase(),
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: snow,
            fontSize: widget.size * .4,
          ),
        ),
      ),
    );
    return ClipOval(
      child: SizedBox.square(
        dimension: widget.size,
        child: FutureBuilder<Uint8List>(
          future: photo,
          builder: (_, snap) => snap.hasData
              ? Image.memory(
                  snap.data!,
                  fit: BoxFit.cover,
                  cacheWidth: (widget.size * 3).round(),
                  errorBuilder: (_, _, _) => fallback,
                )
              : fallback,
        ),
      ),
    );
  }
}

class LineItem extends StatelessWidget {
  const LineItem(
    this.title, {
    super.key,
    this.detail,
    this.leading,
    this.trailing,
    this.onTap,
    this.destructive = false,
  });
  final String title;
  final String? detail;
  final Widget? leading, trailing;
  final VoidCallback? onTap;
  final bool destructive;
  @override
  Widget build(BuildContext context) {
    final content = Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 13)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: bodyText.copyWith(
                    color: destructive ? coral : snow,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -.25,
                  ),
                ),
                if (detail != null) ...[
                  const SizedBox(height: 3),
                  Text(detail!, style: caption.copyWith(fontSize: 14)),
                ],
              ],
            ),
          ),
          if (trailing != null)
            trailing!
          else if (onTap != null)
            const Icon(CupertinoIcons.chevron_right, size: 16, color: dim),
        ],
      ),
    );
    final item = onTap == null
        ? content
        : Press(onTap: onTap, haptic: false, child: content);
    if (context.findAncestorWidgetOfExactType<Glass>() != null) return item;
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x20ffffff), width: .5)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: item,
      ),
    );
  }
}

class Empty extends StatelessWidget {
  const Empty(this.text, {super.key, this.action, this.label = 'Try again'});
  final String text, label;
  final VoidCallback? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            action == null
                ? CupertinoIcons.circle_grid_hex
                : CupertinoIcons.arrow_clockwise,
            size: 28,
            color: dim,
          ),
          const SizedBox(height: 12),
          Text(text, style: caption, textAlign: TextAlign.center),
          if (action != null)
            CupertinoButton(onPressed: action, child: Text(label)),
        ],
      ),
    ),
  );
}

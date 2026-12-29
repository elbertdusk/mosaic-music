import 'dart:ui' show ImageFilter;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const cyan = Color(0xFF00D4FF),
    ocean = Color(0xFF008CFF),
    ink = Color(0xFF050508),
    snow = Color(0xFFF5F5F7),
    dim = Color(0xFFA1A1AA),
    mint = Color(0xFF30D158),
    coral = Color(0xFFFF453A),
    panel = Color(0xFF16161B);
Color bubbleColor(String? theme, bool mine) => switch (theme) {
  'aurora' => mine ? const Color(0xFF00506A) : const Color(0xFF122C38),
  'midnight' => mine ? const Color(0xFF303058) : const Color(0xFF191929),
  _ => mine ? const Color(0xFF063A50) : panel,
};

const edge = Color(0x22FFFFFF);
const heading = TextStyle(
  color: snow,
  fontSize: 34,
  letterSpacing: -1.4,
  fontWeight: FontWeight.w700,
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

class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = 24,
    this.blur = 20,
    this.padding,
  });
  final Widget child;
  final double radius, blur;
  final EdgeInsetsGeometry? padding;
  @override
  Widget build(BuildContext context) {
    final rounding = BorderRadius.circular(radius);
    return ClipRSuperellipse(
      borderRadius: rounding,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: const Color(0xAC191A20),
            shape: RoundedSuperellipseBorder(
              borderRadius: rounding,
              side: const BorderSide(color: Color(0x35FFFFFF)),
            ),
          ),
          child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
        ),
      ),
    );
  }
}

class Pill extends StatelessWidget {
  const Pill({
    super.key,
    required this.label,
    required this.onPressed,
    this.primary = true,
    this.icon,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final fg = primary ? ink : snow;
    return CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
      color: primary ? cyan : panel,
      borderRadius: BorderRadius.circular(48),
      onPressed: onPressed == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onPressed!();
            },
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, color: fg, size: 21),
            const SizedBox(width: 9),
          ],
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: onPressed == null ? dim : fg,
                fontWeight: FontWeight.w600,
                fontSize: 17,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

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
  Widget build(BuildContext context) => CupertinoTextField(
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
    decoration: BoxDecoration(
      color: panel,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: edge),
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
    final fallback = ColoredBox(
      color: const Color(0xFF13363E),
      child: Center(
        child: Text(
          widget.name.isEmpty
              ? '•'
              : widget.name.characters.first.toUpperCase(),
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: cyan,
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
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 13)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: bodyText.copyWith(color: destructive ? coral : snow),
                ),
                if (detail != null) Text(detail!, style: caption),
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
    return onTap == null
        ? content
        : CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: onTap,
            child: content,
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
          Text(text, style: caption, textAlign: TextAlign.center),
          if (action != null)
            CupertinoButton(onPressed: action, child: Text(label)),
        ],
      ),
    ),
  );
}

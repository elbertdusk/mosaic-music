import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/design.dart';

Future<String?> choose(
  BuildContext context,
  String title,
  List<String> actions, {
  Set<String> destructive = const {},
}) => showCupertinoModalPopup<String>(
  context: context,
  builder: (ctx) => CupertinoActionSheet(
    title: Text(title),
    actions: [
      for (final action in actions)
        CupertinoActionSheetAction(
          isDestructiveAction: destructive.contains(action),
          onPressed: () => Navigator.pop(ctx, action),
          child: Text(action),
        ),
    ],
    cancelButton: CupertinoActionSheetAction(
      onPressed: () => Navigator.pop(ctx),
      child: const Text('Cancel'),
    ),
  ),
);

Future<String?> roomPrompt(
  BuildContext context,
  String title, {
  String initial = '',
  String? hint,
  int length = 80,
  bool number = false,
}) {
  String value = initial;
  return showCupertinoDialog<String>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
      content: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: CupertinoTextFormFieldRow(
          padding: EdgeInsets.zero,
          initialValue: initial,
          autofocus: true,
          placeholder: hint,
          keyboardType: number ? TextInputType.number : TextInputType.text,
          style: bodyText,
          maxLength: length,
          onChanged: (s) => value = s,
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx, value.trim()),
          child: const Text('Save'),
        ),
      ],
    ),
  );
}

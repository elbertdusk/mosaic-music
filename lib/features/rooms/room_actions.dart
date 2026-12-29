import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/design.dart';

Future<String?> choose(
  BuildContext context,
  String title,
  List<String> actions, {
  Set<String> destructive = const {},
}) => glassActions(
  context,
  {for (final action in actions) action: action},
  title: title,
  danger: destructive,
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

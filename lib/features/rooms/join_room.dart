import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/data.dart';
import '../../core/design.dart';
import '../../core/session.dart';
import '../discovery/directory.dart' show openRoom;

String? parseRoomId(String value) {
  final input = value.trim().toLowerCase();
  final id = input.startsWith('mosaic://room/')
      ? input.substring('mosaic://room/'.length)
      : input;
  return RegExp(r'^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$').hasMatch(id)
      ? id
      : null;
}

/// RLS checks the recipient and server expiry. Fetch room details from the
/// lobby RPC only after the user chooses an invitation.
final invitationsProvider = FutureProvider.autoDispose<List<RowData>>(
  (ref) async => db
      .from('room_invites')
      .select('room_id,expires_at')
      .eq('recipient_id', me)
      .order('expires_at', ascending: true)
      .limit(50),
);

class JoinRoomScreen extends ConsumerStatefulWidget {
  const JoinRoomScreen({super.key});
  @override
  ConsumerState<JoinRoomScreen> createState() => _JoinState();
}

class _JoinState extends ConsumerState<JoinRoomScreen> {
  final code = TextEditingController();
  String? issue;
  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> preview(String input) async {
    final id = parseRoomId(input);
    if (id == null) {
      setState(
        () => issue = 'Enter the complete room ID or a Mosaic room link.',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => issue = null);
    await openRoom(context, id);
    if (mounted) ref.invalidate(invitationsProvider);
  }

  Future<void> paste() async {
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      final id = parseRoomId(clip?.text ?? '');
      if (id == null) {
        setState(() => issue = 'The clipboard does not contain a room ID.');
        return;
      }
      code.text = id;
      setState(() => issue = null);
    } catch (_) {
      if (mounted) setState(() => issue = 'Paste the room ID into the field.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final invites = ref.watch(invitationsProvider);
    return GlassPage(
      title: 'Join room',
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(
          sideInset(context),
          22,
          sideInset(context),
          52,
        ),
        children: [
          ValueListenableBuilder<ActiveRoom?>(
            valueListenable: activeRoom,
            builder: (_, room, _) => room == null
                ? const SizedBox.shrink()
                : LineItem(
                    room.title,
                    detail: 'Return to active session',
                    leading: const Icon(CupertinoIcons.waveform, color: cyan),
                    onTap: () => preview(room.id),
                  ),
          ),
          const Text('Have a room ID?', style: heading),
          const SizedBox(height: 12),
          const Text(
            'Preview the room and check available seats before you join. Your microphone starts off.',
            style: caption,
          ),
          const SizedBox(height: 24),
          Glass(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(child: Text('Room ID', style: subhead)),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: paste,
                      child: const Text('Paste'),
                    ),
                  ],
                ),
                Field(
                  code,
                  'Room ID or Mosaic link',
                  onChanged: (_) {
                    if (issue != null) setState(() => issue = null);
                  },
                  onSubmit: preview,
                ),
                if (issue != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(issue!, style: caption.copyWith(color: coral)),
                  ),
                const SizedBox(height: 16),
                Pill(
                  label: 'Preview room',
                  icon: CupertinoIcons.arrow_right,
                  onPressed: () => preview(code.text),
                ),
              ],
            ),
          ),
          Section(
            'Invitations',
            action: 'Refresh',
            onTap: () => ref.invalidate(invitationsProvider),
          ),
          if (invites.isLoading) const GlassSpinner(),
          if (invites.hasError)
            Empty(
              'Couldn’t check invitations.',
              action: () => ref.invalidate(invitationsProvider),
            ),
          if (invites.asData?.value.isEmpty == true)
            const LineItem(
              'No pending invites',
              detail: 'Invitations from your friends appear here.',
              leading: Icon(CupertinoIcons.envelope, color: dim),
            ),
          for (final row in invites.asData?.value ?? const <RowData>[])
            LineItem(
              'Room · ${(row['room_id'] as String).substring(0, 8).toUpperCase()}',
              detail:
                  'Expires ${DateTime.parse(row['expires_at']).toLocal().toString().substring(0, 16)}',
              leading: const Icon(CupertinoIcons.envelope_open, color: cyan),
              onTap: () => preview(row['room_id']),
            ),
        ],
      ),
    );
  }
}

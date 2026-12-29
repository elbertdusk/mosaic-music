import 'dart:async';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/data.dart' show preferencesProvider;
import '../../core/design.dart';
import 'room_actions.dart';
import 'room_controller.dart';

class RoomChat extends ConsumerStatefulWidget {
  const RoomChat({super.key, required this.room});
  final RoomController room;
  @override
  ConsumerState<RoomChat> createState() => _RoomChatState();
}

class _RoomChatState extends ConsumerState<RoomChat> {
  final draft = TextEditingController();
  final focus = FocusNode();
  RoomController get room => widget.room;
  bool sending = false, search = false;
  String query = '';
  RoomData? reply, edit;
  DateTime? lastTyping;
  Timer? ticker;
  @override
  void initState() {
    super.initState();
    room.addListener(_syncExpiry);
    _syncExpiry();
  }

  RoomData? current(RoomData? item) {
    if (item == null) {
      return null;
    }
    return room.messages
        .where(
          (m) =>
              m['id'] == item['id'] &&
              m['removed_at'] == null &&
              (m['expires_at'] == null || future(m['expires_at'])),
        )
        .firstOrNull;
  }

  // Never retain a quote or an edit buffer for a deleted or expired message.
  // Schedule just the next visual change, even in an idle room.
  void _syncExpiry() {
    ticker?.cancel();
    final pending = current(edit);
    if (edit != null && pending == null) {
      draft.clear();
    }
    edit = pending;
    reply = current(reply);
    final now = DateTime.now();
    DateTime? next;
    void check(String? time) {
      if (time == null) {
        return;
      }
      final date = DateTime.parse(time);
      if (date.isAfter(now) && (next == null || date.isBefore(next!))) {
        next = date;
      }
    }

    for (final person in room.people) {
      check(person['typing_until']);
    }
    for (final row in room.messages) {
      check(row['expires_at']);
    }
    if (next != null) {
      ticker = Timer(next!.difference(now), () {
        if (mounted) {
          setState(_syncExpiry);
        }
      });
    }
  }

  @override
  void dispose() {
    room.removeListener(_syncExpiry);
    ticker?.cancel();
    draft.dispose();
    focus.dispose();
    super.dispose();
  }

  bool future(String? value) =>
      value != null && DateTime.parse(value).isAfter(DateTime.now());
  Future<void> send() async {
    final text = draft.text.trim();
    if (text.isEmpty || sending) {
      return;
    }
    setState(() => sending = true);
    await attempt(context, () async {
      if (edit != null) {
        await room.messageAction(edit!['id'], 'edit', text);
      } else {
        await room.post(text, reply?['id']);
      }
      if (mounted) {
        draft.clear();
        reply = null;
        edit = null;
      }
    });
    if (mounted) {
      setState(() => sending = false);
    }
  }

  Future<void> menu(RoomData message) async {
    if (message['removed_at'] != null) {
      return;
    }
    final mine = message['sender_id'] == room.uid;
    final action = await choose(
      context,
      room.name(message['sender_id']),
      [
        if (room.can('chat')) ...['Reply', 'React', if (mine) 'Edit'],
        'Copy',
        if (room.can('edit_room'))
          message['pinned_at'] == null ? 'Pin' : 'Unpin',
        if (!mine) 'Report',
        if (mine || room.can('kick')) 'Remove',
      ],
      destructive: {'Remove', 'Report'},
    );
    if (!mounted || action == null) {
      return;
    }
    final m = current(message);
    if (m == null) {
      return;
    }
    await attempt(context, () async {
      switch (action) {
        case 'Reply':
        case 'Edit':
          setState(() {
            reply = action == 'Reply' ? m : null;
            edit = action == 'Edit' ? m : null;
            if (edit != null) {
              draft.text = m['body'];
            }
            search = false;
            query = '';
          });
          focus.requestFocus();
        case 'Copy':
          await Clipboard.setData(ClipboardData(text: m['body']));
        case 'React':
          final value = await choose(context, 'Reaction', [
            '❤️',
            '🙌',
            '😂',
            '🔥',
            '👍',
            '😮',
          ]);
          if (value != null) {
            await room.messageAction(m['id'], 'react', value);
          }
        case 'Remove':
          if (await confirm(
            context,
            'Remove this message for everyone?',
            'Remove',
          )) {
            await room.messageAction(m['id'], 'remove');
          }
        case 'Report':
          final reason = await roomPrompt(
            context,
            'Report this message',
            hint: 'What happened?',
            length: 500,
          );
          if (reason != null && reason.isNotEmpty) {
            await room.client.from('reports').insert({
              'target_id': m['id'],
              'target_type': 'room_message',
              'reporter_id': room.uid,
              'reason': reason,
            });
            if (mounted) {
              await notice(context, 'Report received.');
            }
          }
        default:
          await room.messageAction(m['id'], action.toLowerCase());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme =
        ref.watch(preferencesProvider).asData?.value['chat_theme'] as String?;
    final typing = room.people
        .where((p) => p['user_id'] != room.uid && future(p['typing_until']))
        .map((p) => p['name'])
        .toList();
    final available = room.messages
        .where((m) => m['expires_at'] == null || future(m['expires_at']))
        .toList();
    final rows = available
        .where(
          (m) =>
              m['body'].toString().toLowerCase().contains(query.toLowerCase()),
        )
        .toList();
    final pinned = available.where((m) => m['pinned_at'] != null).firstOrNull;
    final reference = edit ?? reply;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: search
                    ? CupertinoSearchTextField(
                        placeholder: 'Search loaded messages',
                        autofocus: true,
                        onChanged: (s) => setState(() => query = s),
                      )
                    : pinned == null
                    ? Text('Room chat', style: caption)
                    : CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: () => menu(pinned),
                        child: Row(
                          children: [
                            const Icon(
                              CupertinoIcons.pin_fill,
                              color: cyan,
                              size: 15,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                pinned['body'],
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                style: caption,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
              CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => setState(() {
                  search = !search;
                  query = '';
                }),
                child: Icon(
                  search ? CupertinoIcons.xmark : CupertinoIcons.search,
                  size: 19,
                  color: dim,
                  semanticLabel: 'Toggle search',
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: rows.isEmpty && room.messages.length < room.messageLimit
              ? Empty(
                  search ? 'No matching messages.' : 'Say hello to the room.',
                )
              : ListView.builder(
                  reverse: true,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                  itemCount: rows.length + 1,
                  itemBuilder: (context, index) {
                    if (index == rows.length) {
                      return room.messages.length >= room.messageLimit &&
                              room.messageLimit < 1000
                          ? CupertinoButton(
                              onPressed: () {
                                room.messageLimit = (room.messageLimit + 100)
                                    .clamp(1, 1000)
                                    .toInt();
                                unawaited(room.refresh('chat'));
                              },
                              child: const Text('Earlier messages'),
                            )
                          : const SizedBox();
                    }
                    final m = rows[index];
                    final mine = m['sender_id'] == room.uid;
                    final removed = m['removed_at'] != null;
                    final quoted = available
                        .where((q) => q['id'] == m['reply_to'])
                        .firstOrNull;
                    final reactions = <String, int>{};
                    for (final r in (m['message_reactions'] as List? ?? [])) {
                      reactions.update(
                        r['emoji'],
                        (n) => n + 1,
                        ifAbsent: () => 1,
                      );
                    }
                    final time = DateTime.parse(m['created_at']).toLocal();
                    return Align(
                      alignment: mine
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: GestureDetector(
                        onLongPress: () => menu(m),
                        onTap: () => menu(m),
                        child: Container(
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.sizeOf(context).width * .78,
                          ),
                          margin: const EdgeInsets.only(bottom: 9),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: bubbleColor(theme, mine),
                            borderRadius: BorderRadius.circular(19),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!mine)
                                Text(
                                  room.name(m['sender_id']),
                                  style: const TextStyle(
                                    color: cyan,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                              if (m['reply_to'] != null)
                                Text(
                                  '↳ ${quoted?['body'] ?? 'Earlier message'}',
                                  style: caption,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              Text(
                                m['body'],
                                style: removed ? caption : bodyText,
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${m['edited_at'] != null ? 'Edited · ' : ''}${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
                                style: caption.copyWith(fontSize: 11),
                              ),
                              if (reactions.isNotEmpty)
                                Text(
                                  reactions.entries
                                      .map((e) => '${e.key} ${e.value}')
                                      .join('  '),
                                  style: caption,
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (typing.isNotEmpty)
          Text(
            '${typing.first} ${typing.length == 1 ? 'is' : 'and others are'} typing…',
            style: caption,
          ),
        if (reference != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${edit != null ? 'Editing' : 'Replying'} · ${reference['body']}',
                    style: caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                CupertinoButton(
                  onPressed: () => setState(() {
                    if (edit != null) {
                      draft.clear();
                    }
                    reply = null;
                    edit = null;
                  }),
                  child: const Icon(CupertinoIcons.xmark_circle),
                ),
              ],
            ),
          ),
        if (room.can('chat'))
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
            child: Glass(
              radius: 27,
              padding: const EdgeInsets.only(
                left: 15,
                right: 4,
                top: 3,
                bottom: 3,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: CupertinoTextField(
                      focusNode: focus,
                      controller: draft,
                      enabled: !sending,
                      maxLines: 4,
                      minLines: 1,
                      maxLength: 4000,
                      decoration: null,
                      placeholder: 'Message the room',
                      style: bodyText,
                      onChanged: (s) {
                        final now = DateTime.now();
                        if (s.trim().isNotEmpty &&
                            (lastTyping == null ||
                                now.difference(lastTyping!).inSeconds >= 3)) {
                          lastTyping = now;
                          unawaited(room.typing());
                        }
                      },
                    ),
                  ),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: sending ? null : send,
                    child: sending
                        ? const CupertinoActivityIndicator()
                        : const Icon(
                            CupertinoIcons.arrow_up_circle_fill,
                            color: cyan,
                            size: 35,
                            semanticLabel: 'Send',
                          ),
                  ),
                ],
              ),
            ),
          )
        else
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Chat is read only for your role.', style: caption),
          ),
      ],
    );
  }
}

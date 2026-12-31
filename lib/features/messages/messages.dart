import 'dart:async';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:native_liquid_glass/native_liquid_glass.dart' as ng;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/data.dart';
import '../../core/design.dart';
import '../discovery/directory.dart';
import '../rooms/room_actions.dart' show roomPrompt;

final requestsProvider = FutureProvider.autoDispose<List<RowData>>(
  (ref) async => rows(await db.rpc('pending_requests')),
);
final activityProvider = FutureProvider.autoDispose<List<RowData>>(
  (ref) async => rows(await db.rpc('friend_activity')),
);

String activityLine(RowData peer, List<RowData> activity) {
  final current = activity.where((a) => a['id'] == peer['id']).firstOrNull;
  if (current?['listening'] != null) {
    return 'Listening to ${current!['listening']}';
  }
  if (current?['room_title'] != null) return 'In ${current!['room_title']}';
  if (current?['online'] == true) return 'Online';
  if (current?['last_seen'] != null) {
    return 'Last seen ${DateFormat.MMMd().add_Hm().format(DateTime.parse(current!['last_seen']).toLocal())}';
  }
  return '@${peer['username']}';
}

Future<String?> menu(
  BuildContext context,
  Map<String, String> choices, {
  String? title,
}) => glassActions(
  context,
  choices,
  title: title,
  danger: const {'delete', 'remove', 'block', 'reject'},
);

class MessagesTab extends ConsumerStatefulWidget {
  const MessagesTab({super.key});
  @override
  ConsumerState<MessagesTab> createState() => _MessagesState();
}

class _MessagesState extends ConsumerState<MessagesTab> {
  final search = TextEditingController();
  String query = '';
  int filter = 0;
  bool busy = false;
  bool composing = false, showRequests = false;
  void switchView({bool compose = false, bool requests = false}) {
    search.clear();
    setState(() {
      composing = compose;
      showRequests = requests;
      query = '';
      filter = 0;
    });
  }

  String summary(RowData peer, List<RowData> activity) {
    final preview = peer['preview'] as String?;
    if (preview == null) return activityLine(peer, activity);
    final sent = DateTime.parse(peer['last_sent']).toLocal();
    final age = DateTime.now().difference(sent);
    final time = age.inMinutes < 1
        ? 'now'
        : age.inHours < 1
        ? '${age.inMinutes}m'
        : age.inDays < 1
        ? '${age.inHours}h'
        : DateFormat.MMMd().format(sent);
    return '$time · $preview';
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> choose(String peer, String action) async {
    if (busy) return;
    if (action == 'open') {
      if (composing) switchView();
      await context.push('/thread/$peer');
      return;
    }
    if (['block', 'remove'].contains(action) &&
        !await confirm(
          context,
          action == 'block'
              ? 'Block this person and remove the friendship?'
              : 'Remove this friend?',
          action == 'block' ? 'Block' : 'Remove',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() => busy = true);
    await attempt(context, () async {
      final links = db.from('friendships');
      switch (action) {
        case 'add':
          await links.insert({'requester_id': me, 'recipient_id': peer});
        case 'accept':
          await links
              .update({'status': 'accepted'})
              .eq('requester_id', peer)
              .eq('recipient_id', me);
        case 'remove':
        case 'reject':
          await links.delete().or(
            'and(requester_id.eq.$me,recipient_id.eq.$peer),and(requester_id.eq.$peer,recipient_id.eq.$me)',
          );
        case 'block':
          await db.from('blocked_users').insert({
            'blocker_id': me,
            'blocked_id': peer,
          });
        default:
          await db.rpc(
            'message_request',
            params: {'p_peer': peer, 'p_op': action},
          );
      }
      if (mounted) {
        ref.invalidate(contactsProvider);
        ref.invalidate(requestsProvider);
        search.clear();
        setState(() => query = '');
        if (action == 'accepted') {
          await context.push('/thread/$peer');
        } else if (action == 'request') {
          await notice(context, 'Message request sent.');
        }
      }
    });
    if (mounted) setState(() => busy = false);
  }

  Future<void> find() async {
    final handle = query;
    await attempt(context, () async {
      final result = rows(
        await db.rpc('find_person', params: {'p_username': handle}),
      );
      if (!mounted) return;
      if (result.isEmpty) {
        await notice(context, 'No available account matches that username.');
        return;
      }
      final action = await menu(context, {
        'add': 'Add friend',
        'request': 'Request a conversation',
        'block': 'Block',
      }, title: '@$handle');
      if (action != null && mounted) await choose(result.first['id'], action);
    });
  }

  @override
  Widget build(BuildContext context) {
    final people = ref.watch(contactsProvider);
    final activity = ref.watch(activityProvider).asData?.value ?? <RowData>[];
    final list = (people.asData?.value ?? [])
        .where(
          (p) => '${p['username']} ${p['display_name']}'.toLowerCase().contains(
            query,
          ),
        )
        .toList();
    final requests = ref.watch(requestsProvider).asData?.value ?? [];
    final online = activity
        .where((row) => row['online'] == true)
        .map((row) => row['id'])
        .toSet();
    final pending =
        list.where((p) => p['relation'] == 'received').length + requests.length;
    final active = list
        .where((p) => p['relation'] == 'friend' && online.contains(p['id']))
        .toList();
    final filtered = list
        .where(
          (p) => showRequests
              ? p['relation'] == 'received'
              : p['relation'] != 'received' || query.isNotEmpty,
        )
        .where(
          (p) => switch (filter) {
            1 => (p['unread'] ?? 0) > 0,
            2 => p['relation'] == 'friend' && online.contains(p['id']),
            _ => true,
          },
        )
        .toList();
    return ListView(
      padding: pageInsets(context),
      children: [
        Row(
          children: [
            if (showRequests || composing)
              CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => switchView(),
                child: const Icon(
                  CupertinoIcons.chevron_back,
                  semanticLabel: 'Back to messages',
                ),
              ),
            Expanded(
              child: Text(
                showRequests
                    ? 'Requests'
                    : composing
                    ? 'New message'
                    : 'Messages',
                style: heading,
              ),
            ),
            if (!showRequests && !composing)
              Glass(
                radius: 26,
                child: Press(
                  label: 'New message',
                  onTap: () => switchView(compose: true),
                  child: const Icon(CupertinoIcons.square_pencil, color: snow),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (!showRequests)
          Field(
            search,
            composing ? 'Enter a name or username' : 'Search messages by name',
            prefix: const Padding(
              padding: EdgeInsets.only(left: 16),
              child: Icon(CupertinoIcons.search, color: dim, size: 21),
            ),
            onChanged: (value) => setState(
              () => query = value.trim().toLowerCase().replaceFirst('@', ''),
            ),
            onSubmit: (_) => find(),
            maxLength: 24,
          ),
        const SizedBox(height: 16),
        if (!showRequests &&
            !composing &&
            query.isEmpty &&
            filter == 0 &&
            active.isNotEmpty)
          SizedBox(
            height: 108,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: active.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, index) {
                final p = active[index];
                return GestureDetector(
                  onTap: () => choose(p['id'], 'open'),
                  child: SizedBox(
                    width: 72,
                    child: Column(
                      children: [
                        Stack(
                          children: [
                            Avatar(
                              p['display_name'] ?? p['username'],
                              path: p['avatar_path'],
                              size: 64,
                            ),
                            const Positioned(
                              right: 0,
                              bottom: 0,
                              child: Icon(
                                CupertinoIcons.circle_fill,
                                size: 16,
                                color: mint,
                                semanticLabel: 'Active now',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          p['username'],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: caption.copyWith(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        if (!showRequests && !composing)
          GlassSegments<int>(
            groupValue: filter,
            children: const {
              0: Text('All'),
              1: Text('Unread'),
              2: Text('Online'),
            },
            onValueChanged: (i) => setState(() => filter = i ?? 0),
          ),
        const SizedBox(height: 12),
        if (query.length >= 3 && list.isEmpty)
          LineItem(
            'Look up @$query',
            leading: const Icon(CupertinoIcons.person_add, color: cyan),
            onTap: find,
          ),
        if (!showRequests && !composing)
          Section(
            'Chats',
            action: pending > 0 ? 'Requests ($pending)' : 'Requests',
            onTap: () => switchView(requests: true),
          ),
        if (showRequests && pending == 0 && !people.isLoading)
          const Empty('No new requests.'),
        if (showRequests && requests.isNotEmpty)
          const Section('Message requests'),
        if (showRequests)
          for (final req in requests)
            LineItem(
              'Conversation request',
              detail: '@${req["username"]} wants to chat.',
              onTap: () async {
                final op = await menu(context, {
                  'accepted': 'Accept',
                  'rejected': 'Decline',
                  'block': 'Block',
                });
                if (mounted && op != null) await choose(req['sender_id'], op);
              },
            ),
        if (showRequests && filtered.isNotEmpty)
          const Section('Friend requests'),
        if (busy || people.isLoading) const GlassSpinner(),
        if (people.hasError)
          Empty(
            'Couldn’t fetch conversations.',
            action: () => ref.invalidate(contactsProvider),
          ),
        if (!showRequests && people.hasValue && list.isEmpty && query.isEmpty)
          const Glass(
            padding: EdgeInsets.all(20),
            child: FeatureHeading(
              CupertinoIcons.person_add,
              'Find a friend',
              'Enter their exact username to start a conversation.',
            ),
          ),
        if (!showRequests && list.isNotEmpty && filtered.isEmpty && filter != 0)
          Empty(
            filter == 1 ? 'All caught up.' : 'No friends online right now.',
            label: 'Show everyone',
            action: () => setState(() => filter = 0),
          ),
        for (final p in filtered)
          LineItem(
            p['display_name'] ?? '@${p['username']}',
            leading: Stack(
              children: [
                Avatar(
                  p['display_name'] ?? p['username'],
                  path: p['avatar_path'],
                  size: 52,
                ),
                if (online.contains(p['id']) && p['relation'] == 'friend')
                  Positioned(
                    right: 1,
                    bottom: 1,
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: mint,
                        border: Border.all(color: ink, width: 2),
                      ),
                    ),
                  ),
              ],
            ),
            detail: switch (p['relation']) {
              'sent' => 'Friend request sent',
              'received' => 'Wants to be friends',
              _ => summary(p, activity),
            },
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if ((p['unread'] ?? 0) > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: cyan,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      '${p['unread']}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: ink,
                      ),
                    ),
                  ),
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: () => options(p),
                  child: const Icon(
                    CupertinoIcons.ellipsis,
                    size: 20,
                    color: dim,
                  ),
                ),
              ],
            ),
            onTap: () => ['sent', 'received'].contains(p['relation'])
                ? options(p)
                : choose(p['id'], 'open'),
          ),
      ],
    );
  }

  Future<void> options(RowData p) async {
    final action = await menu(context, switch (p['relation']) {
      'received' => {
        'accept': 'Accept request',
        'reject': 'Decline',
        'block': 'Block',
      },
      'sent' => {'remove': 'Cancel request', 'block': 'Block'},
      'friend' => {
        'open': 'Message',
        'remove': 'Remove friend',
        'block': 'Block',
      },
      _ => {'open': 'Message', 'add': 'Add friend', 'block': 'Block'},
    }, title: '@${p['username']}');
    if (mounted && action != null) await choose(p['id'], action);
  }
}

bool visibleMessage(RowData message, DateTime now) {
  final expiry = message['expires_at'];
  return expiry == null ||
      (expiry is String && DateTime.tryParse(expiry)?.isAfter(now) == true);
}

bool canForwardText(RowData message, String sender) =>
    message['sender_id'] == sender &&
    message['expires_at'] == null &&
    message['kind'] == 'text' &&
    message['attachment_ref'] == null;

class ThreadScreen extends ConsumerStatefulWidget {
  const ThreadScreen({super.key, required this.peer});
  final String peer;
  @override
  ConsumerState<ThreadScreen> createState() => _ThreadState();
}

class _ThreadState extends ConsumerState<ThreadScreen> {
  final draft = TextEditingController(), filter = TextEditingController();
  final scroll = ScrollController();
  late final RealtimeChannel channel;
  List<RowData> messages = [], reactions = [];
  String? reply, edit;
  bool loading = true,
      sending = false,
      typing = false,
      searching = false,
      error = false;
  Timer? expiry, debounce, retry, disappearance;
  int limit = 70, rev = 0;
  DateTime lastTyped = DateTime(2000);
  String get peer => widget.peer;
  @override
  void initState() {
    super.initState();
    channel = db.channel('thread-$peer');
    for (final table in [
      'direct_messages',
      'thread_activity',
      'message_reactions',
    ]) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (_) {
          if (mounted)
            debounce ??= Timer(const Duration(milliseconds: 180), () {
              debounce = null;
              if (mounted) load();
            });
        },
      );
    }
    channel.subscribe((status, _) {
      if (mounted && status == RealtimeSubscribeStatus.subscribed) load();
    });
    load();
    retry = Timer.periodic(const Duration(seconds: 30), (_) => load());
  }

  @override
  void dispose() {
    disappearance?.cancel();
    expiry?.cancel();
    debounce?.cancel();
    retry?.cancel();
    draft.dispose();
    filter.dispose();
    scroll.dispose();
    unawaited(db.removeChannel(channel));
    super.dispose();
  }

  void prune() {
    disappearance?.cancel();
    final now = DateTime.now();
    messages = messages.where((m) => visibleMessage(m, now)).toList();
    if (edit != null && !messages.any((m) => m['id'] == edit)) {
      draft.clear();
      edit = null;
    }
    if (reply != null && !messages.any((m) => m['id'] == reply)) reply = null;
    DateTime? next;
    for (final row in messages) {
      if (row['expires_at'] == null) continue;
      final date = DateTime.parse(row['expires_at']);
      if (next == null || date.isBefore(next)) next = date;
    }
    if (next != null) {
      disappearance = Timer(next.difference(now), () {
        if (mounted) setState(prune);
      });
    }
  }

  Future<void> load() async {
    if (!mounted) return;
    final ticket = ++rev;
    try {
      final result = await db
          .from('direct_messages')
          .select()
          .or(
            'and(sender_id.eq.$me,recipient_id.eq.$peer),and(sender_id.eq.$peer,recipient_id.eq.$me)',
          )
          .order('created_at')
          .limit(limit);
      final emotes = result.isEmpty
          ? <RowData>[]
          : await db
                .from('message_reactions')
                .select()
                .inFilter(
                  'direct_message',
                  result.take(100).map((r) => r['id'] as String).toList(),
                );
      final signal = await db
          .from('thread_activity')
          .select('typing_until')
          .eq('sender_id', peer)
          .maybeSingle();
      if (!mounted || ticket != rev) return;
      final until = signal == null
          ? null
          : DateTime.tryParse(signal['typing_until']);
      setState(() {
        messages = result;
        prune();
        reactions = emotes;
        loading = false;
        error = false;
        typing = until?.isAfter(DateTime.now()) ?? false;
      });
      expiry?.cancel();
      if (typing) {
        expiry = Timer(until!.difference(DateTime.now()), () {
          if (mounted) setState(() => typing = false);
        });
      }
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          ModalRoute.of(context)?.isCurrent == true) {
        await db.rpc('read_thread', params: {'p_peer': peer});
      }
    } catch (_) {
      if (mounted && ticket == rev) {
        setState(() {
          loading = false;
          error = true;
        });
      }
    }
  }

  Future<void> command(String id, String op, [String? value]) async {
    await db.rpc(
      'direct_action',
      params: {'p_message': id, 'p_action': op, 'p_value': value},
    );
  }

  Future<void> send() async {
    final value = draft.text.trim();
    if (value.isEmpty || sending) return;
    setState(() => sending = true);
    await attempt(context, () async {
      if (edit != null) {
        await command(edit!, 'edit', value);
      } else if (reply != null) {
        await command(reply!, 'reply', value);
      } else {
        await db.from('direct_messages').insert({
          'sender_id': me,
          'recipient_id': peer,
          'body': value,
        });
      }
      if (!mounted) return;
      draft.clear();
      edit = null;
      reply = null;
      ref.invalidate(contactsProvider);
      if (scroll.hasClients) scroll.jumpTo(0);
      await load();
    });
    if (mounted) setState(() => sending = false);
  }

  Future<void> actions(RowData msg) async {
    final mine = msg['sender_id'] == me;
    final action = await menu(context, {
      'reply': 'Reply',
      'react': 'React',
      'copy': 'Copy',
      if (mine) ...{
        if (msg['forwarded'] != true) 'edit': 'Edit',
        if (msg['pinned_at'] == null) 'pin': 'Pin' else 'unpin': 'Unpin',
        if (canForwardText(msg, me)) 'forward': 'Forward',
        'delete': 'Delete',
      } else
        'report': 'Report message',
    });
    if (!mounted || action == null) return;
    if (!messages.any(
      (m) => m['id'] == msg['id'] && visibleMessage(m, DateTime.now()),
    )) {
      return;
    }
    switch (action) {
      case 'pin':
      case 'unpin':
        await attempt(context, () async {
          await command(msg['id'], action);
          await load();
        });
      case 'report':
        final reason = await roomPrompt(
          context,
          'Report this message',
          hint: 'What happened?',
          length: 500,
        );
        if (!mounted || reason == null || reason.isEmpty) return;
        await attempt(context, () async {
          await db.from('reports').insert({
            'target_id': msg['id'],
            'target_type': 'direct_message',
            'reporter_id': me,
            'reason': reason,
          });
          if (mounted) {
            await notice(context, 'Thank you. Your report has been submitted.');
          }
        });
      case 'forward':
        final choices = {
          for (final person
              in ref.read(contactsProvider).asData?.value ?? <RowData>[])
            if (person['relation'] == 'friend' && person['id'] != peer)
              person['id'] as String: '@${person['username']}',
        };
        if (choices.isEmpty) {
          await notice(context, 'No other friends to forward to.');
          return;
        }
        final target = await menu(
          context,
          choices,
          title: 'Forward your text to a friend',
        );
        if (!mounted || target == null) return;
        if (!await confirm(
              context,
              'Send this text to ${choices[target]}?',
              'Forward',
            ) ||
            !mounted) {
          return;
        }
        await attempt(context, () async {
          await command(msg['id'], 'forward', target);
          ref.invalidate(contactsProvider);
          if (mounted) await notice(context, 'Message forwarded.');
        });
      case 'copy':
        await Clipboard.setData(ClipboardData(text: msg['body']));
      case 'reply':
      case 'edit':
        setState(() {
          edit = action == 'edit' ? msg['id'] : null;
          reply = action == 'reply' ? msg['id'] : null;
          draft.text = edit != null ? msg['body'] : '';
        });
      case 'react':
        final emoji = await menu(context, {
          for (final e in ['❤️', '😂', '🔥', '👍', '😢', '🎶']) e: e,
        });
        if (mounted && emoji != null) {
          await attempt(context, () async {
            await command(msg['id'], 'react', emoji);
            await load();
          });
        }
      case 'delete':
        if (await confirm(
              context,
              'Delete this message for both of you?',
              'Delete',
            ) &&
            mounted) {
          await attempt(context, () async {
            await command(msg['id'], 'delete');
            await load();
          });
        }
    }
  }

  void signal(String value) {
    if (value.isEmpty || DateTime.now().difference(lastTyped).inSeconds < 3) {
      return;
    }
    lastTyped = DateTime.now();
    unawaited(() async {
      try {
        await db.rpc('signal_typing', params: {'p_peer': peer});
      } catch (_) {}
    }());
  }

  @override
  Widget build(BuildContext context) {
    final person = ref
        .watch(contactsProvider)
        .asData
        ?.value
        .where((p) => p['id'] == peer)
        .firstOrNull;
    final theme =
        ref.watch(preferencesProvider).asData?.value['chat_theme'] as String?;
    final pinned = messages.where((m) => m['pinned_at'] != null).toList()
      ..sort(
        (a, b) => DateTime.parse(
          b['pinned_at'],
        ).compareTo(DateTime.parse(a['pinned_at'])),
      );
    final list = messages
        .where(
          (m) => m['body'].toString().toLowerCase().contains(
            filter.text.toLowerCase(),
          ),
        )
        .toList();
    return GlassPage(
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              child: Row(
                children: [
                  Glass(
                    radius: 24,
                    child: Press(
                      label: 'Back',
                      onTap: () => context.pop(),
                      child: const Icon(CupertinoIcons.back, color: snow),
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (person != null) ...[
                    Avatar(
                      person['display_name'] ?? person['username'] ?? '',
                      path: person['avatar_path'],
                      size: 38,
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Text(
                      person?['display_name'] ??
                          person?['username'] ??
                          'Messages',
                      style: subhead,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Glass(
                    radius: 24,
                    child: Press(
                      label: searching ? 'Close search' : 'Search messages',
                      onTap: () => setState(() {
                        searching = !searching;
                        filter.clear();
                      }),
                      child: Icon(
                        searching
                            ? CupertinoIcons.xmark
                            : CupertinoIcons.search,
                        color: snow,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (!searching && pinned.isNotEmpty)
              CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                onPressed: () => actions(pinned.first),
                child: Row(
                  children: [
                    const Icon(CupertinoIcons.pin_fill, size: 15, color: cyan),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        pinned.first['body'],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: caption,
                      ),
                    ),
                  ],
                ),
              ),
            if (searching)
              Field(
                filter,
                'Search loaded messages',
                onChanged: (_) => setState(() {}),
              ),
            if (error)
              Empty('Couldn’t refresh the conversation.', action: load),
            Expanded(
              child: loading
                  ? const Center(child: GlassSpinner())
                  : ListView.builder(
                      controller: scroll,
                      reverse: true,
                      padding: const EdgeInsets.all(16),
                      itemCount: list.length + 1,
                      itemBuilder: (ctx, i) {
                        if (i == list.length) {
                          return messages.length >= limit && limit < 1000
                              ? CupertinoButton(
                                  onPressed: () {
                                    limit = (limit + 70).clamp(1, 1000);
                                    load();
                                  },
                                  child: const Text('Load older messages'),
                                )
                              : const SizedBox.shrink();
                        }
                        final m = list[i];
                        final mine = m['sender_id'] == me;
                        final parent = messages
                            .where((x) => x['id'] == m['reply_to'])
                            .firstOrNull;
                        final emoji = reactions
                            .where((x) => x['direct_message'] == m['id'])
                            .map((r) => r['emoji'])
                            .join(' ');
                        return Align(
                          alignment: mine
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: GestureDetector(
                            onLongPress: () => actions(m),
                            onHorizontalDragEnd: (event) {
                              if ((event.primaryVelocity ?? 0) > 220 &&
                                  edit == null) {
                                HapticFeedback.selectionClick();
                                setState(() => reply = m['id']);
                              }
                            },
                            onDoubleTap: () => attempt(context, () async {
                              await command(m['id'], 'react', '❤️');
                              await load();
                            }),
                            child: Container(
                              margin: const EdgeInsets.symmetric(vertical: 3),
                              padding: const EdgeInsets.symmetric(
                                vertical: 10,
                                horizontal: 15,
                              ),
                              constraints: BoxConstraints(
                                maxWidth: MediaQuery.sizeOf(ctx).width * .76,
                              ),
                              decoration: messageSurface(theme, mine),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (m['forwarded'] == true)
                                    const Text('Forwarded', style: caption),
                                  if (m['pinned_at'] != null)
                                    const Text('Pinned', style: caption),
                                  if (parent != null)
                                    Text(
                                      '↳ ${parent['body']}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: caption,
                                    ),
                                  Text(m['body'], style: bodyText),
                                  if (emoji.isNotEmpty) Text(emoji),
                                  Text(
                                    '${DateFormat.Hm().format(DateTime.parse(m['created_at']).toLocal())}${m['edited_at'] != null ? ' · Edited' : ''}${mine && m['read_at'] != null ? ' · Read' : ''}',
                                    style: caption.copyWith(fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (typing) const Text('Typing…', style: caption),
            if (edit != null || reply != null)
              Row(
                children: [
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      edit != null
                          ? 'Editing message'
                          : "Replying to ${messages.where((m) => m['id'] == reply).firstOrNull?['body'] ?? 'message'}",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: caption,
                    ),
                  ),
                  CupertinoButton(
                    onPressed: () => setState(() {
                      edit = null;
                      reply = null;
                      draft.clear();
                    }),
                    child: const Icon(CupertinoIcons.xmark),
                  ),
                ],
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Field(
                      draft,
                      'Message',
                      onChanged: signal,
                      onSubmit: (_) => send(),
                      maxLength: 4000,
                    ),
                  ),
                  CupertinoButton(
                    onPressed: sending ? null : send,
                    child: const Icon(
                      CupertinoIcons.arrow_up_circle_fill,
                      semanticLabel: 'Send message',
                      size: 36,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AlertsScreen extends ConsumerWidget {
  const AlertsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(alertsProvider);
    Future<void> markAll() => attempt(context, () async {
      await db
          .from('notifications')
          .update({'read_at': DateTime.now().toUtc().toIso8601String()})
          .eq('user_id', me)
          .isFilter('read_at', null);
      if (context.mounted) ref.invalidate(alertsProvider);
    });
    return GlassPage(
      title: 'Notifications',
      trailing: nativeGlass
          ? ng.LiquidGlassMenu.icon(
              icon: const ng.NativeLiquidGlassIcon.sfSymbol('ellipsis'),
              menuTitle: 'Notifications',
              items: const [
                ng.LiquidGlassMenuItem(id: 'read', title: 'Mark all as read'),
                ng.LiquidGlassMenuItem(id: 'refresh', title: 'Refresh'),
              ],
              onItemSelected: (choice) {
                if (choice == 'read') markAll();
                if (choice == 'refresh') ref.invalidate(alertsProvider);
              },
            )
          : CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: markAll,
              child: const Text('Read all'),
            ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            if (data.isLoading) const GlassSpinner(),
            if (data.hasError)
              Empty(
                'Couldn’t refresh.',
                action: () => ref.invalidate(alertsProvider),
              ),
            if (data.asData?.value.isEmpty == true)
              const Empty('All caught up.'),
            for (final n in data.asData?.value ?? <RowData>[])
              LineItem(
                switch (n['kind']) {
                  'dm' => 'New message',
                  'session' => 'A room session started',
                  'mention' => 'You were mentioned',
                  'invitation' => 'Room invitation',
                  'friend_request' => 'Friend request',
                  _ => 'New activity',
                },
                detail: DateFormat.MMMd().add_Hm().format(
                  DateTime.parse(n['created_at']).toLocal(),
                ),
                leading: Icon(
                  CupertinoIcons.bell_fill,
                  color: n['read_at'] == null ? cyan : dim,
                ),
                onTap: () => attempt(context, () async {
                  await db
                      .from('notifications')
                      .update({
                        'read_at': DateTime.now().toUtc().toIso8601String(),
                      })
                      .eq('id', n['id']);
                  if (!context.mounted) return;
                  ref.invalidate(alertsProvider);
                  if (n['room_id'] != null) {
                    await openRoom(context, n['room_id']);
                  } else if (n['actor_id'] != null && n['kind'] == 'dm') {
                    await context.push('/thread/${n['actor_id']}');
                  } else {
                    context.pop('messages');
                  }
                }),
              ),
          ],
        ),
      ),
    );
  }
}

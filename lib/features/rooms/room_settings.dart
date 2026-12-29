import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

import '../../core/design.dart';
import 'room_actions.dart';
import 'room_controller.dart';

class RoomSettings extends StatelessWidget {
  const RoomSettings({super.key, required this.room});
  final RoomController room;

  Future<void> changeNumber(
    BuildContext context,
    String field,
    String title, {
    int? max,
    bool optional = false,
    bool zero = false,
  }) async {
    final value = field == 'capacity'
        ? (room.lobby?['capacity'])
        : room.settings[field];
    final input = await roomPrompt(
      context,
      title,
      initial: value?.toString() ?? '',
      number: true,
      length: 10,
      hint: optional ? 'Blank for no limit' : 'Limit',
    );
    if (input == null || !context.mounted) {
      return;
    }
    final n = int.tryParse(input);
    if (!(optional && input.isEmpty) &&
        (n == null || n < (zero ? 0 : 1) || n > (max ?? 2147483647))) {
      await notice(
        context,
        'Enter a number from ${zero ? 0 : 1} to ${max ?? 2147483647}.',
      );
      return;
    }
    await attempt(context, () async {
      if (field == 'capacity') {
        await room.client.rpc(
          'set_room_capacity',
          params: {'p_room': room.id, 'p_capacity': n},
        );
        await room.refresh();
      } else {
        await room.changeSettings({field: n});
      }
    });
  }

  Future<void> history(BuildContext context) async {
    await attempt(context, () async {
      final rows = await room.client
          .from('moderation_actions')
          .select(
            'target_id,actor_id,action,reason,created_at,expires_at,revoked_at',
          )
          .eq('room_id', room.id)
          .order('created_at', ascending: false)
          .limit(100);
      if (!context.mounted || !room.owner) {
        return;
      }
      String when(String date) =>
          DateTime.parse(date).toLocal().toString().substring(0, 16);
      String who(String? id) {
        if (id == null) {
          return 'Moderator';
        }
        final name = room.name(id);
        return name == 'Room member' ? 'Member ${id.substring(0, 4)}' : name;
      }

      String summary(RoomData row) {
        final expires = row['expires_at'];
        final revoked = row['revoked_at'];
        final status = revoked != null
            ? ' · Revoked ${when(revoked)}'
            : expires == null
            ? ''
            : ' · Until ${when(expires)}';
        return "${when(row['created_at'])} · ${who(row['actor_id'])}$status";
      }

      await Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => CupertinoPageScaffold(
            backgroundColor: ink,
            navigationBar: const CupertinoNavigationBar(
              middle: Text('Moderation history'),
            ),
            child: SafeArea(
              child: ListView(
                padding: const EdgeInsets.all(22),
                children: [
                  if (rows.isEmpty) const Empty('No moderation actions yet.'),
                  if (rows.length == 100)
                    const Text(
                      'Showing the latest 100 actions.',
                      style: caption,
                    ),
                  for (final row in rows) ...[
                    Section("${who(row['target_id'])} · ${row['action']}"),
                    Text(summary(row), style: caption),
                    const SizedBox(height: 6),
                    Text(row['reason'], style: bodyText),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    });
  }

  Future<void> notifications(BuildContext context) async {
    final mode = await choose(context, 'Room notifications', [
      'All activity',
      'Mentions only',
      'Mute for one hour',
      'Mute for one day',
      'Mute indefinitely',
    ]);
    if (mode == null || !context.mounted) {
      return;
    }
    final duration = switch (mode) {
      'Mute for one hour' => const Duration(hours: 1),
      'Mute for one day' => const Duration(days: 1),
      _ => null,
    };
    await attempt(context, () async {
      final update = {
        'mode': switch (mode) {
          'Mentions only' => 'mentions',
          'Mute indefinitely' => 'mute',
          _ => 'all',
        },
        'muted_until': duration == null
            ? null
            : DateTime.now().toUtc().add(duration).toIso8601String(),
      };
      final query = room.client.from('room_notification_preferences');
      if (room.notifications.isEmpty) {
        await query.insert({
          'room_id': room.id,
          'user_id': room.uid,
          ...update,
        });
      } else {
        await query
            .update(update)
            .eq('room_id', room.id)
            .eq('user_id', room.uid);
      }
      await room.refresh('settings');
    });
  }

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
    backgroundColor: ink,
    navigationBar: const CupertinoNavigationBar(middle: Text('Room settings')),
    child: SafeArea(
      child: ListenableBuilder(
        listenable: room,
        builder: (context, _) {
          if (!room.connected) {
            return const Empty('Room settings are unavailable.');
          }
          final cfg = room.settings;
          final muted = DateTime.tryParse(
            room.notifications['muted_until'] ?? '',
          )?.toLocal();
          Widget toggle(String id, String title, {String? detail}) => LineItem(
            title,
            detail: detail,
            trailing: CupertinoSwitch(
              value: cfg[id] == true,
              activeTrackColor: cyan,
              onChanged: (value) =>
                  attempt(context, () => room.changeSettings({id: value})),
            ),
          );
          Widget number(
            String id,
            String title, {
            String? detail,
            int? max,
            bool optional = false,
            bool zero = false,
          }) => LineItem(
            title,
            detail: detail,
            trailing: Text(
              (id == 'capacity' ? (room.lobby?['capacity']) : cfg[id])
                      ?.toString() ??
                  'No limit',
              style: bodyText.copyWith(color: cyan),
            ),
            onTap: () => changeNumber(
              context,
              id,
              title,
              max: max,
              optional: optional,
              zero: zero,
            ),
          );
          return ListView(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 32),
            children: [
              LineItem(
                'Room name',
                detail: room.title,
                onTap: !room.can('edit_room')
                    ? null
                    : () async {
                        final title = await roomPrompt(
                          context,
                          'Room name',
                          initial: room.title,
                        );
                        if (title == null ||
                            title.isEmpty ||
                            !context.mounted) {
                          return;
                        }
                        await attempt(context, () async {
                          await room.client
                              .from('rooms')
                              .update({'title': title})
                              .eq('id', room.id)
                              .select('id')
                              .single();
                          await room.refresh();
                        });
                      },
              ),
              LineItem(
                'Notifications',
                detail: muted != null && muted.isAfter(DateTime.now())
                    ? 'Muted until ${muted.toString().substring(0, 16)}'
                    : switch (room.notifications['mode']) {
                        'mentions' => 'Mentions only',
                        'mute' => 'Muted',
                        _ => 'All activity',
                      },
                onTap: () => notifications(context),
              ),
              LineItem(
                'Copy room ID',
                detail: room.lobby?['visibility'] == 'private'
                    ? 'A private room still requires an invitation.'
                    : 'Share this ID to let people find your room.',
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: room.id));
                  if (context.mounted) {
                    await notice(context, 'Room ID copied.');
                  }
                },
              ),
              if (room.owner) ...[
                const Section('Access'),
                number(
                  'capacity',
                  'Participant limit',
                  detail: 'Includes occupied seats during reconnect.',
                ),
                for (final role in ['admin', 'member', 'guest'])
                  LineItem(
                    '${role[0].toUpperCase()}${role.substring(1)} permissions',
                    onTap: () => _openPermissions(context, room, role: role),
                  ),
                LineItem('Moderation history', onTap: () => history(context)),
                const Section('Voice'),
                LineItem(
                  'Voice mode',
                  detail: cfg['voice_mode'] == 'stage' ? 'Stage' : 'Open voice',
                  onTap: () async {
                    final selected = await choose(context, 'Voice mode', [
                      'Open voice',
                      'Stage',
                    ]);
                    if (selected != null && context.mounted) {
                      await attempt(
                        context,
                        () => room.changeSettings({
                          'voice_mode': selected == 'Stage' ? 'stage' : 'open',
                        }),
                      );
                    }
                  },
                ),
                number('max_speakers', 'Maximum speakers', optional: true),
                toggle('raise_hand', 'Raise hand'),
                toggle(
                  'auto_mute',
                  'Auto-mute on join',
                  detail: 'Participants always control their own microphone.',
                ),
                toggle('push_to_talk', 'Push to talk'),
                toggle('speaker_priority', 'Speaker priority'),
                const Section('Files'),
                number(
                  'file_limit_bytes',
                  'Maximum bytes',
                  max: 10000000,
                  detail: 'Up to 10 MB per file.',
                ),
                number(
                  'file_ttl_seconds',
                  'Expire new files after seconds',
                  optional: true,
                ),
                toggle(
                  'allow_download',
                  'Allow access to originals',
                  detail:
                      'Required to preview or save files. Anyone who can view an original can retain a copy.',
                ),
                toggle('presenter_mode', 'Present to room'),
                toggle('allow_individual_view', 'Individual viewing'),
                toggle('allow_annotations', 'Annotations'),
                const Section('Chat'),
                number(
                  'slow_mode_seconds',
                  'Slow mode in seconds',
                  zero: true,
                  max: 3600,
                  detail: 'Set to zero to turn off.',
                ),
                LineItem(
                  'Blocked words',
                  detail:
                      '${(cfg['blocked_words'] as List?)?.length ?? 0} rules',
                  onTap: () async {
                    final entry = await roomPrompt(
                      context,
                      'Blocked words',
                      initial: (cfg['blocked_words'] as List? ?? []).join(', '),
                      length: 2000,
                      hint: 'Separate words with commas',
                    );
                    if (entry == null || !context.mounted) {
                      return;
                    }
                    final words = entry
                        .split(',')
                        .map((w) => w.trim())
                        .where((w) => w.isNotEmpty)
                        .toSet()
                        .toList();
                    if (words.length > 100) {
                      await notice(context, 'Choose up to 100 words.');
                      return;
                    }
                    await attempt(
                      context,
                      () => room.changeSettings({'blocked_words': words}),
                    );
                  },
                ),
              ],
              LineItem(
                'Report room',
                destructive: true,
                onTap: () => _report(context, room, 'room', room.id),
              ),
            ],
          );
        },
      ),
    ),
  );
}

Future<void> _report(
  BuildContext context,
  RoomController room,
  String type,
  String id,
) async {
  final reason = await roomPrompt(
    context,
    'Report $type',
    hint: 'What happened?',
    length: 500,
  );
  if (reason == null || reason.isEmpty || !context.mounted) {
    return;
  }
  await attempt(context, () async {
    await room.client.from('reports').insert({
      'reporter_id': room.uid,
      'target_id': id,
      'target_type': type,
      'reason': reason,
    });
    if (context.mounted) {
      await notice(context, 'Report received.');
    }
  });
}

class RoomPeople extends StatelessWidget {
  const RoomPeople({super.key, required this.room});
  final RoomController room;

  Future<void> invite(BuildContext context) async {
    await attempt(context, () async {
      final result = (await room.client.rpc('contacts') as List)
          .cast<RoomData>()
          .where(
            (p) =>
                p['relation'] == 'friend' &&
                !room.people.any((m) => m['user_id'] == p['id']),
          )
          .toList();
      if (!context.mounted) {
        return;
      }
      if (result.isEmpty) {
        await notice(
          context,
          'Add a friend in Messages or choose someone outside this room.',
        );
        return;
      }
      final who = await choose(context, 'Invite a friend', [
        for (final person in result) '@${person['username']}',
      ]);
      if (who == null || !context.mounted) {
        return;
      }
      final match = result.firstWhere((p) => '@${p['username']}' == who);
      await room.client.rpc(
        'invite_to_room',
        params: {'p_room': room.id, 'p_recipient': match['id']},
      );
      if (context.mounted) {
        await notice(
          context,
          'Invitation sent to $who. Invitations last one day.',
        );
      }
    });
  }

  Future<void> manage(BuildContext context, RoomData p) async {
    final id = p['user_id'] as String;
    final name = p['name'] as String;
    final other = p['role'] != 'owner';
    final moderate = other && (room.owner || p['role'] != 'admin');
    final actions = [
      if (room.owner && other) ...[
        'Change role',
        'Personal permissions',
        if (p['active'] == true && room.settings['voice_mode'] == 'stage')
          p['speaker'] == true ? 'Remove from stage' : 'Invite to stage',
      ],
      if (moderate && room.can('kick')) ...[
        'Mute for 15 minutes',
        'Time out for 15 minutes',
        'Kick',
      ],
      if (moderate && room.can('ban')) 'Ban',
      'Report',
      'Block',
    ];
    final action = await choose(
      context,
      name,
      actions,
      destructive: {'Kick', 'Ban', 'Report', 'Block'},
    );
    if (action == null || !context.mounted) {
      return;
    }
    await attempt(context, () async {
      switch (action) {
        case 'Change role':
          final next = await choose(context, 'Role for $name', [
            'Admin',
            'Member',
            'Guest',
          ]);
          if (next == null || !context.mounted) {
            return;
          }
          if (next == 'Admin' &&
              !await confirm(
                context,
                'Grant admin rights to $name?',
                'Grant',
              )) {
            return;
          }
          await room.client
              .from('room_members')
              .update({'role': next.toLowerCase()})
              .eq('room_id', room.id)
              .eq('user_id', id)
              .select('role')
              .single();
        case 'Personal permissions':
          await _openPermissions(context, room, user: id);
        case 'Invite to stage':
        case 'Remove from stage':
          await room.client.rpc(
            'room_voice_action',
            params: {
              'p_session': room.sessionId,
              'p_target': id,
              'p_action': p['speaker'] == true ? 'demote' : 'promote',
            },
          );
        case 'Report':
          await _report(context, room, 'user', id);
        case 'Block':
          if (!await confirm(
            context,
            'Block $name? Your friendship will end.',
            'Block',
          )) {
            return;
          }
          await room.client.from('blocked_users').insert({
            'blocker_id': room.uid,
            'blocked_id': id,
          });
        default:
          final reason = await roomPrompt(
            context,
            '$action · $name',
            hint: 'Reason for moderation',
            length: 500,
          );
          if (reason == null || reason.isEmpty || !context.mounted) {
            return;
          }
          if (!await confirm(context, '$action · $name?', action)) {
            return;
          }
          final op = action.startsWith('Time')
              ? 'timeout'
              : action.startsWith('Mute')
              ? 'mute'
              : action.toLowerCase();
          await room.client.rpc(
            'moderate_room',
            params: {
              'p_room': room.id,
              'p_target': id,
              'p_action': op,
              'p_reason': reason,
              if (op == 'timeout' || op == 'mute')
                'p_until': DateTime.now()
                    .toUtc()
                    .add(const Duration(minutes: 15))
                    .toIso8601String(),
            },
          );
      }
      await room.refresh();
    });
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 26),
    children: [
      if (room.can('invite'))
        Pill(
          label: 'Invite friends',
          icon: CupertinoIcons.person_add,
          onPressed: () => invite(context),
        ),
      for (final online in [true, false])
        if (room.people.any((p) => p['active'] == online)) ...[
          Section(online ? 'Here now' : 'Away'),
          for (final p in room.people.where((p) => p['active'] == online))
            LineItem(
              "${p['name']}${p['user_id'] == room.uid ? ' · You' : ''}",
              detail:
                  "${p['role']}${p['hand'] == true ? ' · Hand raised' : ''}${p['speaker'] == true ? ' · On stage' : ''}",
              leading: Avatar(p['name']),
              trailing: Icon(
                p['mic'] == true
                    ? CupertinoIcons.mic_fill
                    : CupertinoIcons.mic_slash,
                color: p['mic'] == true ? mint : dim,
                size: 20,
                semanticLabel: p['mic'] == true ? 'Mic granted' : 'Mic off',
              ),
              onTap: p['user_id'] == room.uid ? null : () => manage(context, p),
            ),
        ],
    ],
  );
}

Future<void> _openPermissions(
  BuildContext context,
  RoomController room, {
  String? role,
  String? user,
}) async {
  await Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => _Permissions(room: room, role: role, user: user),
    ),
  );
}

class _Permissions extends StatefulWidget {
  const _Permissions({required this.room, this.role, this.user});
  final RoomController room;
  final String? role, user;
  @override
  State<_Permissions> createState() => _PermissionState();
}

class _PermissionState extends State<_Permissions> {
  static const capabilities = {
    'chat': 'Chat',
    'voice': 'Voice',
    'request_song': 'Request songs',
    'control_playback': 'Control playback',
    'upload_file': 'Upload files',
    'invite': 'Invite people',
    'kick': 'Kick, mute and time out',
    'ban': 'Ban',
    'edit_room': 'Edit room',
  };
  RoomController get room => widget.room;
  late Future<Map<String, bool>> future;
  @override
  void initState() {
    super.initState();
    future = load();
  }

  Future<Map<String, bool>> load() async {
    final role = widget.role;
    final rows = await room.client
        .from(
          role == null ? 'room_member_permissions' : 'room_role_permissions',
        )
        .select('capability,allowed')
        .eq('room_id', room.id)
        .eq(role == null ? 'user_id' : 'role', role ?? widget.user!);
    return {for (final row in rows) row['capability']: row['allowed']};
  }

  Future<void> change(String key, String title) async {
    final result = await choose(context, title, ['Allow', 'Deny', 'Inherit']);
    if (result == null || !mounted) {
      return;
    }
    await attempt(context, () async {
      await room.client.rpc(
        'set_room_override',
        params: {
          'p_room': room.id,
          'p_capability': key,
          'p_allowed': result == 'Inherit' ? null : result == 'Allow',
          'p_role': widget.role,
          'p_user': widget.user,
        },
      );
      await room.refresh();
      if (mounted) {
        setState(() => future = load());
      }
    });
  }

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
    backgroundColor: ink,
    navigationBar: CupertinoNavigationBar(
      middle: Text(widget.role ?? room.name(widget.user!)),
    ),
    child: SafeArea(
      child: FutureBuilder<Map<String, bool>>(
        future: future,
        builder: (context, snap) {
          if (snap.hasError) {
            return Empty(
              'Could not load permissions.',
              action: () => setState(() => future = load()),
            );
          }
          if (!snap.hasData) {
            return const Center(child: CupertinoActivityIndicator());
          }
          return ListView(
            padding: const EdgeInsets.all(22),
            children: [
              Text(
                widget.role == null
                    ? 'Personal permissions override role settings.'
                    : 'Role settings override defaults. Personal permissions take priority.',
                style: caption,
              ),
              for (final e in capabilities.entries)
                LineItem(
                  e.value,
                  detail: switch (snap.data![e.key]) {
                    true => 'Allowed',
                    false => 'Denied',
                    null => 'Inherited',
                  },
                  onTap: () => change(e.key, e.value),
                ),
              const SizedBox(height: 20),
              const Text(
                'Only the owner can manage permissions or delete a room.',
                style: caption,
              ),
            ],
          );
        },
      ),
    ),
  );
}

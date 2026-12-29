part of 'profile.dart';

enum _Panel {
  privacy('Privacy'),
  messaging('Messaging'),
  notifications('Notifications');

  const _Panel(this.title);
  final String title;
}

class _Preferences extends ConsumerStatefulWidget {
  const _Preferences(this.panel);
  final _Panel panel;
  @override
  ConsumerState<_Preferences> createState() => _PreferenceState();
}

class _PreferenceState extends ConsumerState<_Preferences> {
  static const audiences = {
    'everyone': 'Everyone',
    'friends': 'Friends only',
    'nobody': 'Nobody',
  };
  static const categories = {
    'dm': 'Direct messages',
    'friend_request': 'Friend requests',
    'invitation': 'Room invitations',
    'friend_activity': 'Friend activity',
    'session': 'Room sessions',
    'mention': 'Mentions',
    'room_chat': 'Room chat',
  };
  static const zones = {
    'Asia/Jakarta': 'Jakarta • WIB',
    'Asia/Makassar': 'Makassar • WITA',
    'Asia/Jayapura': 'Jayapura • WIT',
    'Asia/Singapore': 'Singapore',
    'Asia/Tokyo': 'Tokyo',
    'Europe/London': 'London',
    'Europe/Paris': 'Paris',
    'America/New_York': 'New York',
    'America/Los_Angeles': 'Los Angeles',
    'UTC': 'UTC',
  };
  bool busy = false, push = false;
  RowData prefs = {};
  Object? failure;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final result = await ref.read(preferencesProvider.future);
      final enabled =
          widget.panel == _Panel.notifications && await isPushEnabled();
      if (mounted) {
        setState(() {
          prefs = result;
          push = enabled;
          failure = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => failure = e);
    }
  }

  Future<void> save(RowData patch) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final updated = await db
          .from('preferences')
          .update(patch)
          .eq('user_id', prefs['user_id'])
          .select()
          .single();
      if (mounted) {
        ref.invalidate(preferencesProvider);
        setState(() => prefs = updated);
      }
    } catch (e) {
      if (mounted) await notice(context, friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> togglePush(bool value) async {
    setState(() => busy = true);
    try {
      if (value) {
        if (!await enablePushNotifications()) {
          if (mounted) {
            await notice(
              context,
              'Push could not be enabled. Check notification access in device settings and try again.',
            );
          }
          return;
        }
      } else {
        await disablePushNotifications();
      }
      if (mounted) setState(() => push = value);
    } catch (e) {
      if (mounted) await notice(context, friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget toggle(String label, String key, {String? detail}) => LineItem(
    label,
    detail: detail,
    trailing: CupertinoSwitch(
      value: prefs[key] == true,
      activeTrackColor: cyan,
      onChanged: (v) => save({key: v}),
    ),
  );

  Widget choice(String label, String key, Map<String, String> values) {
    final current = prefs[key]?.toString() ?? 'off';
    return LineItem(
      label,
      detail: values[current] ?? current,
      onTap: () async {
        final selected = await _choose(
          context,
          label,
          values,
          current: current,
        );
        if (selected != null && selected != current && mounted) {
          await save({
            key: key == 'disappearing_seconds'
                ? int.tryParse(selected)
                : selected,
          });
        }
      },
    );
  }

  List<Widget> privacy() => [
    _Group([
      toggle(
        'Invisible mode',
        'invisible',
        detail: 'Hide your activity, room and last seen time.',
      ),
      choice('Profile', 'profile_visibility', audiences),
    ]),
    const Section('Who can see'),
    if (prefs['invisible'] == true)
      const Text(
        'Your visibility choices will apply when you turn off invisible mode.',
        style: caption,
      ),
    _Group([
      choice('Online status', 'online_visibility', audiences),
      choice('Last seen', 'last_seen_visibility', audiences),
      choice('Current room', 'room_visibility', audiences),
      choice('Now playing', 'listening_visibility', audiences),
    ]),
    const Section('Who can send'),
    _Group([
      choice('Friend requests', 'friend_requests', const {
        'everyone': 'Everyone',
        'nobody': 'Nobody',
      }),
      choice('Direct messages', 'direct_messages', audiences),
      choice('Room invitations', 'room_invites', audiences),
    ]),
    const SizedBox(height: 18),
    const Text(
      'Your birthday is always private. People you block cannot view your profile.',
      style: caption,
    ),
  ];

  List<Widget> messaging() => [
    _Group([
      toggle('Read receipts', 'read_receipts'),
      toggle('Typing indicator', 'typing_indicator'),
      toggle('Message requests', 'message_requests'),
    ]),
    const Section('Your messages'),
    _Group([
      choice('Disappearing messages', 'disappearing_seconds', const {
        'off': 'Off',
        '3600': '1 hour',
        '86400': '24 hours',
        '604800': '7 days',
        '2592000': '30 days',
      }),
      choice('Chat theme', 'chat_theme', const {
        'system': 'System',
        'aurora': 'Aurora',
        'midnight': 'Midnight',
      }),
    ]),
    const SizedBox(height: 18),
    const Text(
      'The timer applies to new messages you send. Other people may still save copies.',
      style: caption,
    ),
  ];

  Widget timeRow(String label, String key) {
    final clock = (prefs[key] as String).substring(0, 5);
    return LineItem(
      label,
      detail: clock,
      onTap: () async {
        final start = DateTime.parse('2000-01-01T$clock');
        var selected = start;
        final result = await showCupertinoModalPopup<DateTime>(
          context: context,
          builder: (sheet) => Container(
            color: panel,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      CupertinoButton(
                        onPressed: () => Navigator.pop(sheet),
                        child: const Text('Cancel'),
                      ),
                      Text(label, style: bodyText),
                      CupertinoButton(
                        onPressed: () => Navigator.pop(sheet, selected),
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                  SizedBox(
                    height: 210,
                    child: CupertinoDatePicker(
                      mode: CupertinoDatePickerMode.time,
                      use24hFormat: true,
                      initialDateTime: start,
                      onDateTimeChanged: (value) => selected = value,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        if (result == null || !mounted) return;
        final value = DateFormat('HH:mm').format(result);
        if (value ==
            prefs[key == 'quiet_start' ? 'quiet_end' : 'quiet_start']
                .toString()
                .substring(0, 5)) {
          await notice(context, 'Choose different start and end times.');
          return;
        }
        await save({key: value});
      },
    );
  }

  List<Widget> notifications() {
    final muted = List<String>.from(prefs['muted_categories'] as List);
    final quiet = prefs['quiet_start'] != null;
    return [
      _Group([
        LineItem(
          'Push notifications',
          detail: pushAvailable ? 'This device' : 'Unavailable in this build.',
          trailing: CupertinoSwitch(
            value: push,
            activeTrackColor: cyan,
            onChanged: pushAvailable ? togglePush : null,
          ),
        ),
        toggle(
          'Do Not Disturb',
          'do_not_disturb',
          detail: 'Pause all push alerts. Your inbox still updates.',
        ),
        LineItem(
          'Quiet hours',
          trailing: CupertinoSwitch(
            value: quiet,
            activeTrackColor: cyan,
            onChanged: (value) => save({
              'quiet_start': value ? '22:00' : null,
              'quiet_end': value ? '07:00' : null,
            }),
          ),
        ),
        if (quiet) ...[
          timeRow('From', 'quiet_start'),
          timeRow('Until', 'quiet_end'),
          choice('Time zone', 'time_zone', zones),
        ],
      ]),
      const Section('Notify me about'),
      _Group([
        for (final category in categories.entries)
          LineItem(
            category.value,
            trailing: CupertinoSwitch(
              value: !muted.contains(category.key),
              activeTrackColor: cyan,
              onChanged: (v) {
                final next = muted.toSet();
                if (v) {
                  next.remove(category.key);
                } else {
                  next.add(category.key);
                }
                save({'muted_categories': next.toList()});
              },
            ),
          ),
      ]),
      const Section('Presentation'),
      _Group([
        toggle('Show previews', 'notification_preview'),
        choice('Sound', 'notification_sound', const {
          'system': 'System default',
          'silent': 'Silent',
        }),
        toggle('Vibration', 'vibration'),
      ]),
      const SizedBox(height: 16),
      const Text(
        'Device settings may limit alerts. Message text is never sent in a push payload.',
        style: caption,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final error = failure;
    if (error != null) {
      return _Screen(widget.panel.title, [
        Empty(friendly(error), action: load),
      ]);
    }
    if (prefs.isEmpty) {
      return _Screen(widget.panel.title, const [
        Center(child: CupertinoActivityIndicator()),
      ]);
    }
    return _Screen(widget.panel.title, switch (widget.panel) {
      _Panel.privacy => privacy(),
      _Panel.messaging => messaging(),
      _Panel.notifications => notifications(),
    }, busy: busy);
  }
}

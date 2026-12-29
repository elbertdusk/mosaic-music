part of 'profile.dart';

enum _View {
  devices('Devices and security'),
  blocked('Blocked people'),
  moderation('Reports and appeals');

  const _View(this.title);
  final String title;
}

class _Safety extends ConsumerStatefulWidget {
  const _Safety(this.view);
  final _View view;
  @override
  ConsumerState<_Safety> createState() => _SafetyState();
}

class _SafetyState extends ConsumerState<_Safety> {
  late Future<List<RowData>> pending = load();
  final username = TextEditingController();
  bool busy = false;

  @override
  void dispose() {
    username.dispose();
    super.dispose();
  }

  Future<List<RowData>> load() async {
    switch (widget.view) {
      case _View.devices:
        return rows(await db.rpc('my_devices'));
      case _View.blocked:
        return rows(await db.rpc('my_blocked_users'));
      case _View.moderation:
        final actions = await db
            .from('moderation_actions')
            .select('id,action,reason,created_at,revoked_at,expires_at')
            .eq('target_id', me)
            .order('created_at')
            .limit(75);
        final appeals = await db
            .from('appeals')
            .select('action_id,status')
            .eq('appellant_id', me);
        final statuses = {
          for (final appeal in appeals) appeal['action_id']: appeal['status'],
        };
        return [
          for (final action in actions)
            {...action, 'appeal': statuses[action['id']]},
        ];
    }
  }

  void refresh() {
    if (mounted) setState(() => pending = load());
  }

  Future<void> perform(Future<void> Function() fn) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await fn();
      refresh();
    } catch (e) {
      if (mounted) await notice(context, friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> changeBlock(RowData user, bool block) async {
    final title = block
        ? 'Block @${user['username']} and remove any friendship?'
        : 'Unblock @${user['username']}?';
    if (!await confirm(context, title, block ? 'Block' : 'Unblock') ||
        !mounted) {
      return;
    }
    final ids = {'blocker_id': me, 'blocked_id': user['id']};
    if (block) {
      await db.from('blocked_users').insert(ids);
    } else {
      await db
          .from('blocked_users')
          .delete()
          .eq('blocker_id', me)
          .eq('blocked_id', user['id']);
    }
    if (!mounted) return;
    username.clear();
    ref.invalidate(contactsProvider);
    ref.invalidate(directoryProvider);
  }

  Future<void> compose(RowData target, {bool appeal = false}) async {
    final success = await Navigator.push<bool>(
      context,
      CupertinoPageRoute(builder: (_) => _Statement(target, appeal: appeal)),
    );
    if (success == true && mounted) {
      username.clear();
      await notice(
        context,
        appeal
            ? 'Your appeal has been submitted.'
            : 'Thank you. Your report has been submitted.',
      );
    }
  }

  Future<void> find(bool block) async {
    final handle = username.text
        .trim()
        .replaceFirst(RegExp(r'^@'), '')
        .toLowerCase();
    if (!RegExp(r'^[a-z0-9_]{3,24}$').hasMatch(handle)) {
      return notice(context, 'Enter an exact username.');
    }
    final found = rows(
      await db.rpc('find_person', params: {'p_username': handle}),
    );
    if (!mounted) return;
    if (found.isEmpty) {
      return notice(context, 'That account is unavailable or private.');
    }
    if (block) {
      await changeBlock(found.single, true);
    } else {
      await compose(found.single);
    }
  }

  List<Widget> peopleSearch({required bool block}) => [
    Field(
      username,
      'Exact username',
      maxLength: 25,
      prefix: const Padding(
        padding: EdgeInsets.only(left: 14),
        child: Text('@', style: caption),
      ),
      onSubmit: (_) => perform(() => find(block)),
    ),
    const SizedBox(height: 12),
    Pill(
      label: block ? 'Block a person' : 'Report a person',
      primary: false,
      onPressed: () => perform(() => find(block)),
    ),
  ];

  String date(dynamic value) => DateFormat(
    'MMM d, y • HH:mm',
  ).format(DateTime.parse(value as String).toLocal());

  List<Widget> devices(List<RowData> items) => [
    const Text('Signed in with Google', style: subhead),
    const SizedBox(height: 7),
    const Text(
      'Manage your Google password and two-step verification in your Google Account.',
      style: caption,
    ),
    const Section('Sessions'),
    if (items.isEmpty) const Empty('There are no other sessions to show.'),
    if (items.isNotEmpty)
      _Group([
        for (final device in items)
          LineItem(
            device['is_current'] == true ? 'This device' : device['label'],
            detail: device['last_seen'] == null
                ? 'Signed in'
                : 'Last active ${date(device['last_seen'])}',
            leading: Icon(
              CupertinoIcons.device_phone_portrait,
              color: device['is_current'] == true ? mint : dim,
            ),
          ),
      ]),
    const SizedBox(height: 18),
    Pill(
      label: 'Sign out other devices',
      primary: false,
      onPressed: () => perform(() async {
        if (!await confirm(
          context,
          'End all your other sessions?',
          'Sign out others',
        )) {
          return;
        }
        await db.auth.signOut(scope: SignOutScope.others);
        if (mounted) {
          await notice(
            context,
            'Other sessions were signed out. Existing access may continue briefly until tokens expire.',
          );
        }
      }),
    ),
  ];

  List<Widget> blocked(List<RowData> items) => [
    ...peopleSearch(block: true),
    const Section('Blocked accounts'),
    if (items.isEmpty) const Empty('No blocked accounts.'),
    if (items.isNotEmpty)
      _Group([
        for (final user in items)
          LineItem(
            '@${user['username']}',
            leading: const Icon(
              CupertinoIcons.person_crop_circle_badge_minus,
              color: dim,
            ),
            onTap: () => perform(() async {
              final value = await _choose(context, '@${user['username']}', {
                'unblock': 'Unblock',
                'report': 'Report',
              });
              if (!mounted) return;
              if (value == 'unblock') await changeBlock(user, false);
              if (value == 'report') await compose(user);
            }),
          ),
      ]),
    const SizedBox(height: 16),
    const Text(
      'Unblocking someone will not restore a friendship.',
      style: caption,
    ),
  ];

  List<Widget> moderation(List<RowData> items) => [
    ...peopleSearch(block: false),
    const Section('Room decisions'),
    if (items.isEmpty) const Empty('No moderation decisions on your account.'),
    for (final action in items) ...[
      _Group([
        LineItem(
          action['action'].toString().toUpperCase(),
          detail: date(action['created_at']),
          leading: const Icon(
            CupertinoIcons.exclamationmark_shield,
            color: dim,
          ),
        ),
        LineItem(
          action['reason'],
          detail: action['revoked_at'] != null
              ? 'Revoked'
              : action['expires_at'] != null
              ? 'Until ${date(action['expires_at'])}'
              : null,
        ),
        if (action['appeal'] != null)
          LineItem('Appeal status', detail: action['appeal'])
        else if (action['revoked_at'] == null)
          LineItem(
            'Submit an appeal',
            onTap: () => perform(() => compose(action, appeal: true)),
          ),
      ]),
      const SizedBox(height: 16),
    ],
  ];

  @override
  Widget build(BuildContext context) => FutureBuilder<List<RowData>>(
    future: pending,
    builder: (_, snapshot) {
      if (snapshot.hasError) {
        return _Screen(widget.view.title, [
          Empty(friendly(snapshot.error!), action: refresh),
        ]);
      }
      final data = snapshot.data;
      if (data == null) {
        return _Screen(widget.view.title, const [
          Center(child: CupertinoActivityIndicator()),
        ]);
      }
      return _Screen(widget.view.title, switch (widget.view) {
        _View.devices => devices(data),
        _View.blocked => blocked(data),
        _View.moderation => moderation(data),
      }, busy: busy);
    },
  );
}

class _Statement extends StatefulWidget {
  const _Statement(this.target, {required this.appeal});
  final RowData target;
  final bool appeal;
  @override
  State<_Statement> createState() => _StatementState();
}

class _StatementState extends State<_Statement> {
  final text = TextEditingController();
  bool busy = false;
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    final statement = text.text.trim();
    if (busy || statement.isEmpty) return;
    setState(() => busy = true);
    try {
      if (widget.appeal) {
        await db.from('appeals').insert({
          'action_id': widget.target['id'],
          'appellant_id': me,
          'statement': statement,
        });
      } else {
        await db.from('reports').insert({
          'target_type': 'user',
          'target_id': widget.target['id'],
          'reporter_id': me,
          'reason': statement,
        });
      }
      if (mounted) Navigator.pop(context, true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => _Screen(widget.appeal ? 'Appeal' : 'Report', [
    Text(
      widget.appeal
          ? 'Why should we review this decision?'
          : 'What happened with @${widget.target['username']}?',
      style: subhead,
    ),
    const SizedBox(height: 10),
    const Text(
      'Include relevant details. Leave out passwords, phone numbers and other sensitive information.',
      style: caption,
    ),
    const SizedBox(height: 20),
    CupertinoTextField(
      controller: text,
      placeholder: 'Write your statement',
      minLines: 5,
      maxLines: 10,
      maxLength: 2000,
      style: bodyText,
      placeholderStyle: caption,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(18),
      ),
      onChanged: (_) => setState(() {}),
    ),
    const SizedBox(height: 20),
    Pill(
      label: widget.appeal ? 'Submit appeal' : 'Submit report',
      onPressed: text.text.trim().isEmpty
          ? null
          : () => attempt(context, submit),
    ),
  ], busy: busy);
}

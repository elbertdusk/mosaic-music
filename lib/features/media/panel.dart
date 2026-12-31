part of 'room_media.dart';

class RoomMediaPanel extends ConsumerStatefulWidget {
  const RoomMediaPanel({
    super.key,
    required this.roomId,
    required this.sessionId,
    required this.visible,
    this.isOwner = false,
  });
  final String roomId, sessionId;
  final bool visible, isOwner;
  @override
  ConsumerState<RoomMediaPanel> createState() => _RoomMediaPanelState();
}

class _RoomMediaPanelState extends ConsumerState<RoomMediaPanel>
    with WidgetsBindingObserver {
  final search = TextEditingController();
  final playlist = TextEditingController();
  final _names = <String, String>{};
  final _music = MediaCoordinator.instance._music;
  String source = 'audius';
  List<RowData>? results;
  ListenGrant? video;
  bool foreground = true, follow = true, busy = false;
  String? expanded;
  String? status;
  int _epoch = 0;
  Timer? _refresh;

  bool get youtube => source == 'youtube';
  String get session => widget.sessionId;
  String get room => widget.roomId;
  MediaGateway get api => ref.read(mediaGateway);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    foreground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _refresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && widget.visible && foreground) {
        ref.invalidate(playbackRules((room: room, source: source)));
      }
    });
  }

  @override
  void dispose() {
    ++_epoch;
    _refresh?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    search.dispose();
    playlist.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(RoomMediaPanel old) {
    super.didUpdateWidget(old);
    if (!widget.visible && old.visible) {
      ++_epoch;
      video = null;
    }
    if (!old.visible && widget.visible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.invalidate(playbackRules((room: room, source: source)));
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    setState(() {
      foreground = state == AppLifecycleState.resumed;
      if (!foreground) {
        ++_epoch;
        video = null;
      }
    });
  }

  Future<void> perform(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      status = null;
    });
    try {
      await task();
    } catch (e) {
      if (mounted) setState(() => status = mediaError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void choose(String? value) {
    if (value == null || busy || value == source) return;
    FocusScope.of(context).unfocus();
    setState(() {
      source = value;
      ++_epoch;
      video = null;
      search.clear();
      expanded = null;
      results = null;
      status = null;
    });
  }

  Future<void> find() async {
    final text = search.text.trim();
    FocusScope.of(context).unfocus();
    if (text.length < 2) {
      setState(() => status = 'Enter at least two characters.');
      return;
    }
    await perform(() async {
      final matches = await api.search(source, text);
      if (!mounted || text != search.text.trim()) return;
      setState(() {
        results = matches;
        for (final item in matches) {
          _names['$source:${item['id']}'] = item['title'] as String;
        }
      });
    });
  }

  Future<void> request(String id) => perform(() async {
    await api.request(session, source, id);
    if (mounted) {
      setState(() {
        results = null;
        search.clear();
        status = 'Added to the room queue.';
      });
    }
  });

  Future<void> command(RowData item, String action, {int? at}) =>
      perform(() async {
        final gateway = api;
        final updated = await gateway.command(item, action, position: at);
        if (mounted &&
            action == 'play' &&
            item['provider'] == 'audius' &&
            _music.session != session &&
            item['session_id'] == session) {
          await _music.join(updated['item'] as RowData, gateway);
        }
      });

  Future<void> watch(RowData item, {required bool sync}) async {
    final version = ++_epoch;
    try {
      final grant = await api.listen(item);
      if (!mounted ||
          !widget.visible ||
          !foreground ||
          version != _epoch ||
          !youtube) {
        return;
      }
      final current = ref.read(roomQueue(session)).asData?.value;
      if (current == null ||
          !current.any(
            (r) =>
                r['id'] == item['id'] &&
                r['revision'] == item['revision'] &&
                r['state'] == 'playing',
          )) {
        return;
      }
      setState(() {
        video = grant;
        follow = sync;
      });
    } catch (e) {
      if (mounted && version == _epoch) {
        setState(() {
          video = null;
          status = mediaError(e);
        });
      }
    }
  }

  void onQueue(AsyncValue<List<RowData>> next) {
    if (video == null || !youtube || !mounted) return;
    final active = next.asData?.value
        .where((r) => r['state'] == 'playing' && r['provider'] == source)
        .firstOrNull;
    if (active == null || active['id'] != video!.row['id']) {
      ++_epoch;
      setState(() => video = null);
    } else if (follow && active['revision'] != video!.row['revision']) {
      unawaited(watch(active, sync: true));
    }
  }

  Future<void> advance(RowData row, RowData rules) => perform(() async {
    final upcoming =
        ref
            .read(roomQueue(session))
            .asData
            ?.value
            .where(
              (item) => item['state'] == 'queued' && item['provider'] == source,
            )
            .toList() ??
        <RowData>[];
    final repeat = rules['repeat_mode'];
    if (repeat == 'one' || (repeat == 'all' && upcoming.isEmpty)) {
      await api.command(row, 'seek', position: 0);
      return;
    }
    final gateway = api;
    final sid = session;
    final provider = source;
    // Only the client that wins the revision check may start the next item.
    await gateway.command(row, 'finish');
    if (upcoming.isEmpty || !mounted) return;
    if (rules['shuffle'] == true) upcoming.shuffle();
    await gateway.command(upcoming.first, 'play');
    if (repeat == 'all' && rules['allow_queue'] == true && mounted) {
      // Repeated songs still go through the normal queue and approval rules.
      await gateway.request(sid, provider, row['media_id'] as String);
    }
  });

  Future<void> changeRules(RowData patch) => perform(() async {
    await api.db
        .from('playback_settings')
        .update(patch)
        .eq('room_id', room)
        .eq('provider', source)
        .select('room_id')
        .single();
    if (mounted) ref.invalidate(playbackRules((room: room, source: source)));
  });

  Future<void> savePlaylist() => perform(() async {
    final title = playlist.text.trim();
    if (title.isEmpty) throw const MediaIssue('Give the playlist a name.');
    await api.db.rpc(
      'save_room_playlist',
      params: {
        'p_room': room,
        'p_title': title,
        'p_session': session,
        'p_source': source,
      },
    );
    if (mounted) {
      playlist.clear();
      ref.invalidate(roomPlaylists(room));
      setState(() => status = 'Playlist saved.');
    }
  });

  @override
  Widget build(BuildContext context) {
    final queue = ref.watch(roomQueue(session));
    ref.listen(roomQueue(session), (_, next) => onQueue(next));
    final rules = ref.watch(playbackRules((room: room, source: source)));
    final list = ref.watch(roomPlaylists(room));
    final entries =
        queue.asData?.value
            .where((row) => row['provider'] == source)
            .toList() ??
        <RowData>[];
    final playing = entries.where((r) => r['state'] == 'playing').firstOrNull;
    final cfg = rules.asData?.value;
    final control = cfg?['control'] == true;
    final canAdd = cfg?['allow_queue'] == true;
    final currentVideo = video;
    final hasFocus =
        widget.visible &&
        foreground &&
        youtube &&
        MediaQuery.viewInsetsOf(context).bottom == 0 &&
        (ModalRoute.of(context)?.isCurrent ?? false);
    return LayoutBuilder(
      builder: (context, box) {
        // Keep the official player visible in a fixed 200px minimum viewport.
        final fits = box.maxHeight >= 342 && box.maxWidth >= 200;
        final showVideo =
            hasFocus &&
            fits &&
            currentVideo != null &&
            playing?['id'] == currentVideo.row['id'];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showVideo)
              SizedBox(
                height: (box.maxWidth * 9 / 16)
                    .clamp(200, box.maxHeight - 128)
                    .toDouble(),
                child: _VideoSurface(
                  key: ValueKey(currentVideo.row['id']),
                  grant: currentVideo,
                  follow: follow,
                ),
              ),
            Expanded(
              child: ListView(
                key: PageStorageKey('media:$source'),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 100),
                children: [
                  if (nativeGlass && canAdd)
                    ng.LiquidGlassSearchScaffold(
                      height: 76,
                      selectedIndex: youtube ? 1 : 0,
                      selectedItemColor: cyan,
                      tabs: const [
                        ng.LiquidGlassTabItem(
                          label: 'Music',
                          icon: ng.NativeLiquidGlassIcon.sfSymbol('music.note'),
                        ),
                        ng.LiquidGlassTabItem(
                          label: 'YouTube',
                          icon: ng.NativeLiquidGlassIcon.sfSymbol(
                            'play.rectangle',
                          ),
                        ),
                      ],
                      tabBuilders: [
                        for (final name in ['Music', 'YouTube'])
                          (_) => Text(name),
                      ],
                      onTabChanged: (i) {
                        if (i == 0 || i == 1) {
                          choose(i == 0 ? 'audius' : 'youtube');
                        }
                      },
                      searchHint: 'Search media',
                      onSearchChanged: (v) {
                        if (mounted && search.text != v) {
                          setState(() {
                            search.text = v;
                            results = null;
                          });
                        }
                      },
                      onSearchSubmitted: (v) {
                        if (mounted && !busy) {
                          search.text = v;
                          unawaited(find());
                        }
                      },
                    )
                  else
                    GlassSegments<String>(
                      groupValue: source,
                      onValueChanged: choose,
                      children: const {
                        'audius': Text('Music'),
                        'youtube': Text('YouTube'),
                      },
                    ),
                  const SizedBox(height: 14),
                  if (busy || queue.isLoading) const GlassSpinner(),
                  if (status != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(status!, style: caption),
                    ),
                  if (queue.hasError)
                    Empty(
                      'Couldn’t load the room queue.',
                      action: () => ref.invalidate(roomQueue(session)),
                    ),
                  if (rules.hasError)
                    Empty(
                      'Couldn’t load the playback settings.',
                      action: () => ref.invalidate(
                        playbackRules((room: room, source: source)),
                      ),
                    ),
                  if (playing != null)
                    _nowPlaying(playing, cfg ?? {}, fits, showVideo),
                  if (canAdd) ...[
                    if (!nativeGlass) ...[
                      const Section('Search'),
                      Row(
                        children: [
                          Expanded(
                            child: Field(
                              search,
                              youtube
                                  ? 'Search YouTube'
                                  : 'Search songs or artists',
                              maxLength: 100,
                              onSubmit: (_) => find(),
                              onChanged: (value) {
                                if (results != null) {
                                  setState(() => results = null);
                                }
                              },
                            ),
                          ),
                          CupertinoButton(
                            onPressed: busy ? null : find,
                            child: const Icon(
                              CupertinoIcons.search,
                              semanticLabel: 'Search',
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      youtube
                          ? 'Watch in the official player while this tab is visible.'
                          : 'Shared listening is limited to tracks with verified rights.',
                      style: caption,
                    ),
                    if (!youtube && results == null && search.text.isEmpty)
                      for (final song in originalSongs.entries)
                        LineItem(
                          song.value.title,
                          detail: 'Mosaic Studio',
                          trailing: const Icon(
                            CupertinoIcons.add_circled,
                            color: cyan,
                            semanticLabel: 'Add to queue',
                          ),
                          onTap: busy ? null : () => request(song.key),
                        ),
                    if (results != null) ...[
                      if (results!.isEmpty)
                        const Empty('No matches. Try another search.'),
                      for (final row in results!)
                        LineItem(
                          row['title'] as String,
                          detail: youtube
                              ? row['channel'] as String
                              : row['artist']['name'] as String,
                          trailing: const Icon(
                            CupertinoIcons.add_circled,
                            color: cyan,
                            semanticLabel: 'Add to queue',
                          ),
                          onTap: busy
                              ? null
                              : () => request(row['id'] as String),
                        ),
                    ],
                  ] else if (cfg != null)
                    const Text(
                      'The queue is closed to new requests.',
                      style: caption,
                    ),
                  Section(
                    'Up next',
                    action: 'Refresh',
                    onTap: () {
                      ref.invalidate(roomQueue(session));
                      ref.invalidate(
                        playbackRules((room: room, source: source)),
                      );
                    },
                  ),
                  if (entries.where((r) => r['state'] != 'playing').isEmpty &&
                      !queue.hasError &&
                      !queue.isLoading)
                    const Text('No upcoming items.', style: caption),
                  for (final row in entries.where(
                    (r) => r['state'] != 'playing',
                  ))
                    _upNext(row, control, playing == null),
                  const SizedBox(height: 12),
                  Section(
                    'Room playlists',
                    action: 'Refresh',
                    onTap: () => ref.invalidate(roomPlaylists(room)),
                  ),
                  if (control && entries.any((r) => r['state'] != 'pending'))
                    Row(
                      children: [
                        Expanded(
                          child: Field(
                            playlist,
                            'Playlist name',
                            maxLength: 100,
                          ),
                        ),
                        CupertinoButton(
                          onPressed: busy ? null : savePlaylist,
                          child: const Text('Save queue'),
                        ),
                      ],
                    ),
                  if (list.hasError)
                    const Text('Playlists unavailable.', style: caption),
                  if (list.asData?.value.isEmpty == true)
                    const Text('No playlists yet.', style: caption),
                  for (final row in list.asData?.value ?? <RowData>[])
                    _album(row, canAdd),
                  if (widget.isOwner && cfg != null)
                    _PlaybackOptions(
                      key: ValueKey(source),
                      rules: cfg,
                      update: changeRules,
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  String label(RowData row) =>
      row['media_label'] as String? ??
      (youtube ? null : originalSongs[row['media_id']]?.title) ??
      _names["$source:${row['media_id']}"] ??
      "${youtube ? 'YouTube' : 'Music'} · ${row['media_id']}";

  Widget _album(RowData row, bool canAdd) {
    final items =
        (row['playlist_items'] as List)
            .cast<RowData>()
            .where((i) => i['provider'] == source)
            .toList()
          ..sort(
            (a, b) => (a['position'] as int).compareTo(b['position'] as int),
          );
    if (items.isEmpty) return const SizedBox.shrink();
    final open = expanded == row['id'];
    return Column(
      children: [
        LineItem(
          row['title'] as String,
          detail: '${items.length} items',
          trailing: Icon(
            open ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down,
            size: 16,
            color: dim,
          ),
          onTap: () =>
              setState(() => expanded = open ? null : row['id'] as String),
        ),
        if (open)
          for (final item in items)
            LineItem(
              label(item),
              trailing: canAdd
                  ? const Icon(CupertinoIcons.plus, color: cyan)
                  : null,
              onTap: canAdd && !busy
                  ? () => request(item['media_id'] as String)
                  : null,
            ),
      ],
    );
  }

  Widget _upNext(RowData row, bool control, bool idle) {
    final pending = row['state'] == 'pending';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LineItem(
          label(row),
          detail: pending ? 'Waiting for approval' : 'Queued',
          leading: Icon(
            youtube
                ? CupertinoIcons.play_rectangle
                : CupertinoIcons.music_note_2,
            color: dim,
          ),
        ),
        if (control && pending)
          Wrap(
            children: [
              _action('Approve', () => command(row, 'approve')),
              _action('Reject', () => command(row, 'reject')),
            ],
          )
        else if (control && idle)
          _action('Play for room', () => command(row, 'play')),
      ],
    );
  }

  Widget _action(String label, VoidCallback onTap) => CupertinoButton(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    onPressed: busy ? null : onTap,
    child: Text(label),
  );
  Widget _nowPlaying(RowData row, RowData cfg, bool fits, bool visible) {
    final running = row['playing_since'] != null;
    final canSync = cfg['synchronized_playback'] == true;
    final resync = canSync && cfg['allow_resync'] == true;
    return Glass(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!youtube) SoundOrbit(height: 166, seed: row['media_id'].hashCode),
          Row(
            children: [
              Icon(
                running ? CupertinoIcons.waveform : CupertinoIcons.pause_fill,
                color: cyan,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(running ? 'Now playing' : 'Paused', style: caption),
            ],
          ),
          const SizedBox(height: 6),
          Text(label(row), style: subhead),
          const SizedBox(height: 10),
          if (youtube) ...[
            if (!fits)
              const Text(
                'Make more room for the video or close the keyboard.',
                style: caption,
              )
            else if (!visible)
              Pill(
                label: 'Watch here',
                onPressed: busy
                    ? null
                    : () => perform(() => watch(row, sync: canSync)),
              )
            else
              Wrap(
                children: [
                  if (canSync)
                    _action(follow ? 'Watch independently' : 'Follow room', () {
                      if (follow) {
                        setState(() => follow = false);
                      } else {
                        unawaited(watch(row, sync: true));
                      }
                    }),
                  if (resync)
                    _action(
                      'Resync',
                      () => perform(() => watch(row, sync: true)),
                    ),
                  _action(
                    'Close video',
                    () => setState(() {
                      ++_epoch;
                      video = null;
                    }),
                  ),
                ],
              ),
          ] else
            ListenableBuilder(
              listenable: _music,
              builder: (context, _) {
                final listening = _music.session == session;
                final music = _music.handler;
                final grant = music?.current;
                String time(Duration value) =>
                    '${value.inMinutes}:${value.inSeconds.remainder(60).toString().padLeft(2, '0')}';
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (listening &&
                        music != null &&
                        grant != null &&
                        grant.row['id'] == row['id'] &&
                        grant.duration.inMilliseconds > 0)
                      StreamBuilder<Duration>(
                        stream: music.player.positionStream,
                        initialData: music.player.position,
                        builder: (context, s) {
                          final position = s.data ?? Duration.zero;
                          return Column(
                            children: [
                              GlassProgress(
                                (position.inMilliseconds /
                                        grant.duration.inMilliseconds)
                                    .clamp(0.0, 1.0),
                              ),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(time(position), style: caption),
                                  Text(time(grant.duration), style: caption),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                    if (_music.issue != null)
                      Text(_music.issue!, style: caption),
                    if (!listening)
                      Pill(
                        label: 'Join listening',
                        onPressed: busy
                            ? null
                            : () => perform(() => _music.join(row, api)),
                      )
                    else
                      Wrap(
                        children: [
                          if (resync)
                            _action(
                              'Resync',
                              () => perform(() => _music.join(row, api)),
                            ),
                          _action(
                            'Stop listening',
                            () => perform(_music.leave),
                          ),
                        ],
                      ),
                  ],
                );
              },
            ),
          if (cfg['control'] == true) ...[
            const SizedBox(height: 8),
            const Text('Room controls', style: caption),
            Wrap(
              children: [
                _action(
                  running ? 'Pause' : 'Resume',
                  () => command(row, running ? 'pause' : 'resume'),
                ),
                _action('Seek', () => perform(() => _seek(row))),
                _action('Advance', () => advance(row, cfg)),
                _action('Skip', () => command(row, 'skip')),
              ],
            ),
          ],
          if (cfg['vote_skip'] == true)
            _action('Vote to skip', () => command(row, 'vote_skip')),
        ],
      ),
    );
  }

  Future<void> _seek(RowData row) async {
    final grant = await api.listen(row);
    if (!mounted) return;
    final end = (grant.duration.inMilliseconds - 1)
        .clamp(1, 2147483647)
        .toDouble();
    var offset = grant.position.inMilliseconds.clamp(0, end).toDouble();
    final seek = await showCupertinoDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => CupertinoAlertDialog(
          title: const Text('Seek for everyone'),
          content: Column(
            children: [
              Text(
                '${(offset / 60000).floor()}:${((offset / 1000).floor() % 60).toString().padLeft(2, '0')}',
              ),
              GlassSlider(
                value: offset,
                max: end,
                onChanged: (v) => update(() => offset = v),
              ),
            ],
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(context, offset.round()),
              child: const Text('Seek'),
            ),
          ],
        ),
      ),
    );
    if (seek != null && mounted) await api.command(row, 'seek', position: seek);
  }
}

class _PlaybackOptions extends StatefulWidget {
  const _PlaybackOptions({
    super.key,
    required this.rules,
    required this.update,
  });
  final RowData rules;
  final Future<void> Function(RowData) update;
  @override
  State<_PlaybackOptions> createState() => _PlaybackOptionsState();
}

class _PlaybackOptionsState extends State<_PlaybackOptions> {
  bool open = false;
  final limit = TextEditingController();
  String? error;

  @override
  void dispose() {
    limit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rules = widget.rules;
    Widget toggle(String field, String title) => LineItem(
      title,
      trailing: GlassToggle(
        activeTrackColor: cyan,
        value: rules[field] == true,
        onChanged: (v) => widget.update({field: v}),
      ),
    );
    Widget segments(String field, Map<String, String> labels) =>
        GlassSegments<String>(
          groupValue: rules[field] as String,
          children: labels.map((id, label) => MapEntry(id, Text(label))),
          onValueChanged: (v) {
            if (v != null) widget.update({field: v});
          },
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Section(
          'Playback settings',
          action: open ? 'Done' : 'Edit',
          onTap: () {
            setState(() {
              open = !open;
              error = null;
              limit.text = rules['queue_limit']?.toString() ?? '';
            });
          },
        ),
        if (open) ...[
          const Text('Who can control playback?', style: caption),
          const SizedBox(height: 10),
          segments('control_mode', const {
            'host': 'Host',
            'permissions': 'By role',
            'shared': 'Shared',
          }),
          toggle('allow_queue', 'Allow requests'),
          if (rules['allow_queue'] == true) ...[
            toggle('request_approval', 'Require approval'),
            Row(
              children: [
                Expanded(
                  child: Field(
                    limit,
                    'Queue limit · blank for none',
                    maxLength: 9,
                    type: TextInputType.number,
                  ),
                ),
                CupertinoButton(
                  onPressed: () {
                    final value = int.tryParse(limit.text.trim());
                    if (limit.text.trim().isNotEmpty &&
                        (value == null || value < 1)) {
                      setState(() => error = 'Use a positive whole number.');
                      return;
                    }
                    FocusScope.of(context).unfocus();
                    setState(() => error = null);
                    unawaited(widget.update({'queue_limit': value}));
                  },
                  child: const Text('Set'),
                ),
              ],
            ),
            if (error != null) Text(error!, style: caption),
          ],
          toggle('synchronized_playback', 'Synchronize playback'),
          if (rules['synchronized_playback'] == true)
            toggle('allow_resync', 'Allow resync'),
          toggle('vote_skip', 'Allow skip votes'),
          if (rules['vote_skip'] == true) ...[
            Text("Votes needed · ${rules['vote_percent']}%", style: caption),
            _Threshold(
              key: ValueKey(rules['vote_percent']),
              initial: rules['vote_percent'] as int,
              onChanged: (value) => widget.update({'vote_percent': value}),
            ),
          ],
          toggle('shuffle', 'Shuffle up next'),
          const Text('Repeat when advancing', style: caption),
          const SizedBox(height: 10),
          segments('repeat_mode', const {
            'off': 'Off',
            'one': 'One',
            'all': 'All',
          }),
        ],
      ],
    );
  }
}

class _Threshold extends StatefulWidget {
  const _Threshold({super.key, required this.initial, required this.onChanged});
  final int initial;
  final ValueChanged<int> onChanged;
  @override
  State<_Threshold> createState() => _ThresholdState();
}

class _ThresholdState extends State<_Threshold> {
  late double value = widget.initial.toDouble();
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: CupertinoSlider(
          value: value,
          min: 1,
          max: 100,
          divisions: 99,
          onChanged: (v) => setState(() => value = v),
          onChangeEnd: (v) => widget.onChanged(v.round()),
        ),
      ),
      Text('${value.round()}%', style: caption),
    ],
  );
}

part of 'room_media.dart';

class _BackgroundMusic extends BaseAudioHandler {
  _BackgroundMusic(this.onStop) {
    player.errorStream.listen((_) => unawaited(stop()));
    player.playbackEventStream.listen(
      (_) => _broadcast(),
      onError: (_) => unawaited(stop()),
    );
    player.playingStream.listen((_) => _broadcast());
    player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed && current?.personal == true)
        unawaited(stop());
    });
  }

  final Future<void> Function() onStop;
  final player = AudioPlayer();
  ListenGrant? current;
  Timer? _expiry;

  void _broadcast() {
    playbackState.add(
      PlaybackState(
        controls: [
          player.playing ? MediaControl.pause : MediaControl.play,
          MediaControl.stop,
        ],
        playing:
            player.playing &&
            player.processingState != ProcessingState.completed,
        processingState: switch (player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        updatePosition: player.position,
        bufferedPosition: player.bufferedPosition,
      ),
    );
  }

  Future<void> follow(ListenGrant grant) async {
    final id = grant.row['media_id'] as String;
    if (!RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(id) ||
        grant.remainingRights <= Duration.zero) {
      await stop();
      return;
    }
    final changed = current?.row['id'] != grant.row['id'];
    current = grant;
    _expiry?.cancel();
    _expiry = Timer(grant.remainingRights, () => unawaited(stop()));
    if (changed) {
      if (MediaCoordinator.instance._voice.room == null) {
        final session = await AudioSession.instance;
        await session.configure(const AudioSessionConfiguration.music());
      }
      if (current != grant) return;
      mediaItem.add(
        MediaItem(
          id: id,
          title: grant.metadata['title'] as String,
          artist: grant.metadata['artist'] as String,
          album: 'Mosaic',
          duration: grant.duration,
        ),
      );
      // Only an approved, rechecked item reaches the provider's public stream.
      // No provider credential is ever sent to Flutter.
      final song = originalSongs[id];
      if (song != null) {
        if (grant.metadata['original'] != id)
          throw const MediaIssue('Invalid track.');
        await player.setAudioSource(
          AudioSource.asset(song.asset),
          initialPosition: grant.position,
        );
      } else {
        final url = Uri.https('api.audius.co', '/v1/tracks/$id/stream', {
          'app_name': 'Mosaic',
        });
        await player.setUrl(url.toString(), initialPosition: grant.position);
      }
    }
    if (current != grant) return;
    if ((player.position - grant.position).abs() >
        const Duration(milliseconds: 450)) {
      await player.seek(grant.position);
    }
    if (current != grant) return;
    if (grant.playing && grant.position < grant.duration) {
      unawaited(play());
    } else {
      await pause();
    }
  }

  @override
  Future<void> play() async {
    final grant = current;
    if (grant == null ||
        !grant.playing ||
        grant.remainingRights <= Duration.zero ||
        grant.position >= grant.duration) {
      return;
    }
    if (!player.playing) {
      try {
        if (!grant.personal) await player.seek(grant.position);
        if (current == grant) await player.play();
      } catch (_) {
        if (current == grant) await stop();
      }
    }
  }

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> stop() => onStop();

  Future<void> release() async {
    current = null;
    _expiry?.cancel();
    await player.stop();
    mediaItem.add(null);
    await super.stop();
  }
}

class _Music extends ChangeNotifier {
  _BackgroundMusic? handler;
  Future<void>? preparing;
  StreamSubscription<List<RowData>>? _queue;
  Timer? _check, _gap;
  String? session, issue;
  int _version = 0;
  int? _revision;
  String? _item;

  Future<void> prepare() => preparing ??= _prepare();

  Future<void> _prepare() async {
    try {
      handler = await AudioService.init(
        builder: () => _BackgroundMusic(leave),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'app.elbertdusk.mosaic.playback',
          androidNotificationChannelName: 'Mosaic music',
          androidNotificationIcon: 'drawable/ic_stat_mosaic',
        ),
      );
    } catch (_) {
      preparing = null;
    }
  }

  Future<void> playPersonal(MediaGateway gateway, String id) async {
    if (session != null)
      throw const MediaIssue('Stop room listening before starting a song.');
    final previous = _version;
    final grant = await gateway.personal(id);
    if (previous != _version) return;
    await leave();
    final version = _version;
    await prepare();
    if (version != _version) return;
    if (handler == null)
      throw const MediaIssue('Audio is unavailable on this device.');
    try {
      await handler!.follow(grant);
      if (version != _version || handler!.current != grant) return;
      notifyListeners();
      _check = Timer.periodic(const Duration(seconds: 30), (_) async {
        try {
          final renewed = await gateway.personal(id);
          if (version == _version &&
              (renewed.duration != grant.duration ||
                  renewed.remainingRights <
                      grant.remainingRights - const Duration(seconds: 2)))
            await leave();
        } catch (_) {
          if (version == _version) await leave();
        }
      });
    } catch (_) {
      if (version == _version) await leave();
      throw const MediaIssue('This stream could not be opened.');
    }
  }

  Future<void> join(RowData first, MediaGateway gateway) async {
    await leave();
    session = first['session_id'] as String;
    final version = _version;
    await prepare();
    if (version != _version) return;
    if (handler == null) {
      session = null;
      throw const MediaIssue(
        'Background playback is unavailable on this device.',
      );
    }
    await _sync(first, gateway);
    if (version != _version || session == null) return;
    _queue = gateway
        .queue(session!)
        .listen(
          (rows) {
            if (version != _version) return;
            final item = rows
                .where(
                  (q) => q['provider'] == 'audius' && q['state'] == 'playing',
                )
                .firstOrNull;
            if (item == null) {
              // Queue advancement commits finish and play in separate transactions.
              _item = null;
              _revision = null;
              unawaited(handler!.pause());
              _gap ??= Timer(const Duration(seconds: 6), () {
                if (version == _version && _item == null) unawaited(leave());
              });
              return;
            }
            _gap?.cancel();
            _gap = null;
            if (_item != item['id'] || _revision != item['revision']) {
              unawaited(_sync(item, gateway));
            }
          },
          onError: (_) {
            if (version == _version) unawaited(leave());
          },
        );
    _check = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_revalidate(gateway, version)),
    );
  }

  Future<void> _revalidate(MediaGateway gateway, int version) async {
    final item = handler?.current?.row;
    if (item == null || version != _version) return;
    try {
      final fresh = await gateway.listen(item);
      if (version != _version ||
          _revision != item['revision'] ||
          _item != item['id']) {
        return;
      }
      if (handler!.player.playing) await handler!.follow(fresh);
    } catch (_) {
      if (version == _version &&
          _revision == item['revision'] &&
          _item == item['id']) {
        await leave();
      }
    }
  }

  Future<void> _sync(RowData item, MediaGateway gateway) async {
    final version = _version;
    _revision = item['revision'] as int;
    _item = item['id'] as String;
    bool active() =>
        version == _version &&
        _item == item['id'] &&
        _revision == item['revision'];
    try {
      final grant = await gateway.listen(item);
      if (!active()) return;
      await handler!.follow(grant);
      notifyListeners();
    } catch (e) {
      if (active()) {
        await leave();
        issue = mediaError(e);
        notifyListeners();
      }
    }
  }

  Future<void> leave() async {
    ++_version;
    final old = _queue;
    _queue = null;
    _check?.cancel();
    _gap?.cancel();
    _gap = null;
    session = null;
    issue = null;
    _item = null;
    _revision = null;
    try {
      await handler?.release();
    } catch (_) {}
    try {
      await old?.cancel();
    } catch (_) {}
    notifyListeners();
  }
}

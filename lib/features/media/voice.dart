part of 'room_media.dart';

class _Voice extends ChangeNotifier {
  lk.Room? room;
  String? session;
  bool busy = false, granted = false, deafened = false;
  bool speaker = true;
  int _generation = 0;
  int _micIntent = 0;
  Timer? _review;
  final volumes = <String, double>{};
  SupabaseClient get db => Supabase.instance.client;
  bool get connected => room?.connectionState == lk.ConnectionState.connected;
  bool get talking => room?.localParticipant?.isMicrophoneEnabled() ?? false;

  Future<void> action(String sid, String op, [String? target]) async {
    await db.rpc(
      'room_voice_action',
      params: {
        'p_session': sid,
        'p_target': target ?? db.auth.currentUser!.id,
        'p_action': op,
      },
    );
  }

  void _onChange() {
    if (room?.connectionState == lk.ConnectionState.disconnected) {
      unawaited(leave());
    } else {
      if (deafened) unawaited(_setDeafened(true));
      notifyListeners();
    }
  }

  Future<void> join(
    String sid, {
    bool speak = false,
    bool reserve = false,
  }) async {
    if (busy) return;
    busy = true;
    notifyListeners();
    final intent = _micIntent;
    try {
      if (session != null && session != sid) await leave();
      session = sid;
      final generation = ++_generation;
      if ((speak || reserve) &&
          !(await Permission.microphone.request()).isGranted) {
        throw const MediaIssue(
          'Enable microphone access in device settings to speak.',
        );
      }
      if (generation != _generation) return;
      if ((speak || reserve) && !granted) {
        await action(sid, 'speak');
        if (generation != _generation) {
          await action(sid, 'release');
          return;
        }
        granted = true;
      }
      if (generation != _generation) return;
      final result = (await db.functions.invoke(
        'mosaic-voice',
        body: {'session_id': sid},
      )).data;
      if (generation != _generation) return;
      await _close();
      if (generation != _generation) return;
      final next = lk.Room();
      room = next;
      await next.connect(result['url'] as String, result['token'] as String);
      if (generation != _generation) return;
      next.addListener(_onChange);
      if (speak &&
          intent == _micIntent &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        await _enable(intent);
      }
      _review = Timer.periodic(
        const Duration(seconds: 12),
        (_) => unawaited(_verify(generation)),
      );
    } catch (_) {
      if (session == sid) await leave();
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _verify(int generation) async {
    if (generation != _generation || session == null) return;
    try {
      final grant = await db.rpc(
        'voice_access',
        params: {'p_session': session!},
      );
      if (generation == _generation &&
          (grant == null || granted && grant['can_publish'] != true)) {
        await leave();
      }
    } catch (_) {
      if (generation == _generation) await leave();
    }
  }

  Future<void> _enable(int intent) async {
    final local = room?.localParticipant;
    if (local == null ||
        !granted ||
        deafened ||
        intent != _micIntent ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    await local.setMicrophoneEnabled(true);
    if (intent != _micIntent) await local.setMicrophoneEnabled(false);
    notifyListeners();
  }

  Future<void> speak(String sid) async {
    if (busy) return;
    ++_micIntent;
    if (session != sid || !connected || !granted) {
      await join(sid, speak: true);
    } else {
      await _enable(_micIntent);
    }
  }

  Future<void> silence() async {
    ++_micIntent;
    if (!talking) return;
    try {
      await room?.localParticipant?.setMicrophoneEnabled(false);
    } catch (_) {
      await leave();
    }
    notifyListeners();
  }

  Future<void> setVolume(String identity, double value) async {
    volumes[identity] = value;
    final person = room?.remoteParticipants[identity];
    if (person != null) {
      for (final track in person.audioTrackPublications) {
        final audio = track.track;
        if (audio != null) {
          await Helper.setVolume(value, audio.mediaStreamTrack);
        }
      }
    }
    notifyListeners();
  }

  Future<void> _setDeafened(bool quiet) async {
    final current = room;
    if (current == null) return;
    try {
      for (final person in current.remoteParticipants.values.toList()) {
        for (final publication in person.audioTrackPublications.toList()) {
          if (quiet != deafened || current != room) return;
          if (quiet && publication.enabled) {
            await publication.disable();
          } else if (!quiet && !publication.enabled) {
            await publication.enable();
          }
        }
      }
    } catch (_) {
      if (quiet && current == room) await leave();
    }
  }

  Future<void> deafen() async {
    deafened = !deafened;
    if (deafened) await silence();
    await _setDeafened(deafened);
    notifyListeners();
  }

  Future<void> routeAudio() async {
    await lk.AudioManager.instance.setSpeakerOutputPreferred(!speaker);
    speaker = !speaker;
    notifyListeners();
  }

  Future<void> _close() async {
    _review?.cancel();
    final previous = room;
    room = null;
    if (previous == null) return;
    previous.removeListener(_onChange);
    try {
      await previous.disconnect();
    } finally {
      await previous.dispose();
    }
  }

  Future<void> leave() async {
    ++_generation;
    ++_micIntent;
    final previous = session;
    session = null;
    granted = false;
    deafened = false;
    volumes.clear();
    try {
      await _close();
    } catch (_) {}
    if (previous != null && db.auth.currentUser != null) {
      try {
        await action(previous, 'release');
      } catch (_) {}
    }
    notifyListeners();
  }
}

final _voiceInfo = FutureProvider.autoDispose
    .family<({List<RowData> people, RowData settings}), String>((
      ref,
      room,
    ) async {
      final db = ref.watch(mediaGateway).db;
      final people = await db.rpc('room_roster', params: {'p_room': room});
      final settings = await db
          .from('room_settings')
          .select()
          .eq('room_id', room)
          .single();
      return (people: (people as List).cast<RowData>(), settings: settings);
    });

class RoomVoicePanel extends ConsumerStatefulWidget {
  const RoomVoicePanel({
    super.key,
    required this.roomId,
    required this.sessionId,
  });
  final String roomId, sessionId;
  @override
  ConsumerState<RoomVoicePanel> createState() => _VoicePanelState();
}

class _VoicePanelState extends ConsumerState<RoomVoicePanel> {
  final voice = MediaCoordinator.instance._voice;
  Timer? poll;
  int? _heldPointer;

  void releaseMic(int? pointer) {
    if (_heldPointer == null || pointer != _heldPointer) return;
    _heldPointer = null;
    if (voice.session == widget.sessionId) unawaited(voice.silence());
  }

  @override
  void initState() {
    super.initState();
    poll = Timer.periodic(const Duration(seconds: 12), (_) {
      if (mounted &&
          (TickerMode.valuesOf(context).enabled || voice.connected)) {
        ref.invalidate(_voiceInfo(widget.roomId));
      }
    });
  }

  @override
  void dispose() {
    releaseMic(_heldPointer);
    poll?.cancel();
    super.dispose();
  }

  Future<void> perform(Future<void> Function() task) async {
    try {
      await task();
    } catch (e) {
      if (mounted) await notice(context, mediaError(e));
    }
    if (mounted) ref.invalidate(_voiceInfo(widget.roomId));
  }

  @override
  Widget build(BuildContext context) {
    final info = ref.watch(_voiceInfo(widget.roomId));
    final user = ref.watch(mediaGateway).db.auth.currentUser?.id;
    final session = widget.sessionId;
    return info.when(
      error: (_, _) => Center(
        child: Pill(
          label: 'Reload voice',
          onPressed: () => ref.invalidate(_voiceInfo(widget.roomId)),
        ),
      ),
      loading: () => const Center(child: CupertinoActivityIndicator()),
      data: (data) => ListenableBuilder(
        listenable: voice,
        builder: (context, _) {
          final people = data.people.where((p) => p['active'] == true);
          final me = people.where((p) => p['user_id'] == user).firstOrNull;
          final owner = me?['role'] == 'owner';
          final stage = data.settings['voice_mode'] == 'stage';
          final allowed = !stage || owner || me?['speaker'] == true;
          final here = voice.session == session && voice.connected;
          final talk = here && voice.talking;
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 120),
            children: [
              Text(stage ? 'On stage' : 'Open voice', style: heading),
              const SizedBox(height: 6),
              Text(
                here
                    ? 'Connected · ${voice.room!.remoteParticipants.length + 1} in voice'
                    : 'Join muted. You control when your mic turns on.',
                style: caption,
              ),
              const SizedBox(height: 22),
              if (voice.busy)
                const CupertinoActivityIndicator()
              else if (!here)
                Pill(
                  label: 'Join voice',
                  icon: CupertinoIcons.headphones,
                  onPressed: () => perform(() => voice.join(session)),
                )
              else ...[
                Glass(
                  padding: const EdgeInsets.symmetric(
                    vertical: 14,
                    horizontal: 8,
                  ),
                  child: Column(
                    children: [
                      if (allowed && data.settings['push_to_talk'] == true)
                        if (!voice.granted)
                          Pill(
                            label: 'Enable push to talk',
                            icon: CupertinoIcons.mic_slash_fill,
                            onPressed: voice.deafened
                                ? null
                                : () => perform(
                                    () => voice.join(session, reserve: true),
                                  ),
                          )
                        else
                          Listener(
                            onPointerDown: voice.deafened
                                ? null
                                : (event) {
                                    if (_heldPointer != null) return;
                                    _heldPointer = event.pointer;
                                    unawaited(
                                      perform(() => voice.speak(session)),
                                    );
                                  },
                            onPointerUp: (event) => releaseMic(event.pointer),
                            onPointerCancel: (event) =>
                                releaseMic(event.pointer),
                            child: Container(
                              alignment: Alignment.center,
                              height: 64,
                              color: const Color(0x01000000),
                              child: Text(
                                talk ? 'Speaking…' : 'Hold to talk',
                                style: subhead.copyWith(
                                  color: voice.deafened ? dim : cyan,
                                ),
                              ),
                            ),
                          )
                      else if (allowed)
                        Pill(
                          label: talk ? 'Mute' : 'Unmute',
                          icon: talk
                              ? CupertinoIcons.mic_fill
                              : CupertinoIcons.mic_slash_fill,
                          onPressed: voice.deafened
                              ? null
                              : () => perform(
                                  () => talk
                                      ? voice.silence()
                                      : voice.speak(session),
                                ),
                        )
                      else if (data.settings['raise_hand'] == true)
                        Pill(
                          label: me?['hand'] == true
                              ? 'Lower hand'
                              : 'Raise hand',
                          icon: CupertinoIcons.hand_raised,
                          onPressed: () => perform(
                            () => voice.action(
                              session,
                              me?['hand'] == true ? 'release' : 'raise',
                            ),
                          ),
                        ),
                      Wrap(
                        alignment: WrapAlignment.center,
                        children: [
                          CupertinoButton(
                            onPressed: () => perform(voice.deafen),
                            child: Text(
                              voice.deafened ? 'Hear room' : 'Deafen',
                            ),
                          ),
                          CupertinoButton(
                            onPressed: () => perform(voice.routeAudio),
                            child: Text(voice.speaker ? 'Earpiece' : 'Speaker'),
                          ),
                          CupertinoButton(
                            onPressed: () => perform(voice.leave),
                            child: const Text(
                              'Leave voice',
                              style: TextStyle(color: coral),
                            ),
                          ),
                        ],
                      ),
                      if (voice.granted && !talk)
                        const Text(
                          'Your speaker slot is reserved until you leave voice.',
                          style: caption,
                          textAlign: TextAlign.center,
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 28),
              const Text('In the room', style: subhead),
              const SizedBox(height: 10),
              for (final p in people) _person(p, user, owner && stage, here),
            ],
          );
        },
      ),
    );
  }

  Widget _person(RowData person, String? me, bool manage, bool here) {
    final id = person['user_id'] as String;
    final remote = here ? voice.room?.remoteParticipants[id] : null;
    final speaking = id == me
        ? here && voice.room?.localParticipant?.isSpeaking == true
        : remote?.isSpeaking == true;
    final speaker = person['speaker'] == true;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                person['hand'] == true
                    ? CupertinoIcons.hand_raised_fill
                    : CupertinoIcons.person_crop_circle_fill,
                color: speaking ? mint : dim,
                size: 28,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '${person['name']}${me == id ? ' · You' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: bodyText,
                ),
              ),
              if (speaking)
                const Text('Speaking', style: TextStyle(color: mint)),
              if (manage && me != id)
                CupertinoButton(
                  onPressed: () => perform(
                    () => voice.action(
                      widget.sessionId,
                      speaker ? 'demote' : 'promote',
                      id,
                    ),
                  ),
                  child: Text(speaker ? 'Remove' : 'Promote'),
                ),
            ],
          ),
          if (remote != null && !voice.deafened)
            Row(
              children: [
                const Icon(CupertinoIcons.speaker_2, size: 16, color: dim),
                Expanded(
                  child: CupertinoSlider(
                    value: voice.volumes[id] ?? 1,
                    onChanged: (v) => performVolume(id, v),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> performVolume(String id, double value) async {
    try {
      await voice.setVolume(id, value);
    } catch (_) {
      if (mounted) {
        await notice(
          context,
          'Individual volume is unavailable on this audio route.',
        );
      }
    }
  }
}

import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../../core/design.dart';
import '../../core/orbit.dart';
import '../../core/session.dart';
import 'media_gateway.dart';
import 'artist_portrait.dart';
import 'room_media.dart';

/// Save only catalog labels. Local saves never confer playback rights.
class SavedTrack {
  const SavedTrack(this.id, this.title, this.artist);
  final String id, title, artist;

  static SavedTrack? from(Object? value) {
    if (value is! Map) return null;
    final artist = value['artist'];
    final name = artist is Map ? artist['name'] : artist;
    final id = value['id'], title = value['title'];
    if (id is! String ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(id) ||
        title is! String ||
        title.trim().isEmpty ||
        title.length > 512 ||
        name is! String ||
        name.trim().isEmpty ||
        name.length > 512)
      return null;
    return SavedTrack(id, title, name);
  }

  Map<String, String> toJson() => {'id': id, 'title': title, 'artist': artist};
}

class MusicLibrary extends ConsumerStatefulWidget {
  const MusicLibrary({super.key, required this.account});
  final String account;
  @override
  ConsumerState<MusicLibrary> createState() => _LibraryState();
}

class _LibraryState extends ConsumerState<MusicLibrary> {
  final field = TextEditingController();
  final playback = MediaCoordinator.instance;
  bool loadingSong = false;
  Future<void> listen(SavedTrack song) async {
    if (loadingSong) return;
    setState(() => loadingSong = true);
    try {
      await playback.playPersonal(ref.read(mediaGateway), song.id);
    } catch (e) {
      if (mounted) await notice(context, mediaError(e));
    } finally {
      if (mounted) setState(() => loadingSong = false);
    }
  }

  static const vault = FlutterSecureStorage();
  String get key => 'mosaic.library.${widget.account}';
  List<SavedTrack>? saved, matches;
  String? status;
  bool searching = false, writing = false, queuing = false;
  int generation = 0, mode = 0;
  List<RowData>? artistMatches;
  RowData? selected;
  int? next;
  final rights = <String, RowData>{};
  List<SavedTrack> parse(List<RowData> data) {
    for (final row in data) {
      rights[row['id'] as String] = row;
    }
    return data.map(SavedTrack.from).whereType<SavedTrack>().toList();
  }

  void reset() {
    generation++;
    status = null;
    matches = null;
    artistMatches = null;
    selected = null;
    next = null;
    searching = false;
    rights.clear();
  }

  Future<void> showArtist(RowData artist, {int offset = 0}) async {
    if (searching) return;
    final epoch = ++generation;
    setState(() {
      selected = artist;
      if (offset == 0) matches = [];
      searching = true;
      status = null;
    });
    try {
      final page = await ref
          .read(mediaGateway)
          .artistPage(artist['id'] as String, offset);
      if (!mounted || epoch != generation) return;
      final ids = matches!.map((e) => e.id).toSet();
      setState(() {
        matches!.addAll(parse(page.tracks).where((t) => ids.add(t.id)));
        next = page.next;
      });
    } catch (e) {
      if (mounted && epoch == generation)
        setState(() {
          status = mediaError(e);
          next = offset;
        });
    } finally {
      if (mounted && epoch == generation) setState(() => searching = false);
    }
  }

  @override
  void initState() {
    super.initState();
    restore();
  }

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  Future<void> restore() async {
    try {
      final raw = await vault.read(key: key);
      final records = raw == null ? [] : jsonDecode(raw) as List;
      final items = records
          .map(SavedTrack.from)
          .whereType<SavedTrack>()
          .take(100)
          .toList();
      if (mounted) setState(() => saved = items);
    } catch (_) {
      if (mounted)
        setState(
          () => status = 'Your saved music is unavailable. Search still works.',
        );
    }
  }

  Future<void> toggle(SavedTrack item) async {
    if (writing || saved == null) return;
    final next = saved!.where((e) => e.id != item.id).toList();
    if (next.length == saved!.length) {
      if (next.length >= 100)
        return notice(context, 'Remove a saved song before adding another.');
      next.insert(0, item);
    }
    setState(() => writing = true);
    try {
      await vault.write(key: key, value: jsonEncode(next));
      if (mounted) setState(() => saved = next);
    } catch (_) {
      if (mounted)
        await notice(context, 'Could not update this device’s library.');
    } finally {
      if (mounted) setState(() => writing = false);
    }
  }

  Future<void> find() async {
    final text = field.text.trim();
    if (text.length < 2) {
      setState(() => status = 'Enter at least two characters.');
      return;
    }
    FocusScope.of(context).unfocus();
    reset();
    final epoch = generation;
    setState(() => searching = true);
    try {
      final gateway = ref.read(mediaGateway);
      if (mode == 1) {
        final found = await gateway.artists(text);
        if (mounted && epoch == generation)
          setState(() => artistMatches = found);
      } else {
        final result = await gateway.search('audius', text);
        if (mounted && epoch == generation)
          setState(() => matches = parse(result));
      }
    } catch (e) {
      if (mounted && generation == epoch)
        setState(() => status = mediaError(e));
    } finally {
      if (mounted && generation == epoch) setState(() => searching = false);
    }
  }

  Future<void> queue(SavedTrack item, ActiveRoom room) async {
    if (queuing || activeRoom.value != room) return;
    setState(() => queuing = true);
    try {
      await ref.read(mediaGateway).request(room.sessionId, 'audius', item.id);
      if (mounted)
        await notice(context, 'Requested “${item.title}” in ${room.title}.');
    } catch (e) {
      if (mounted) await notice(context, mediaError(e));
    } finally {
      if (mounted) setState(() => queuing = false);
    }
  }

  @override
  Widget build(BuildContext context) => GlassPage(
    title: 'Music',
    child: ValueListenableBuilder<ActiveRoom?>(
      valueListenable: activeRoom,
      builder: (context, room, _) {
        final tracks =
            matches ??
            [
              for (final e in originalSongs.entries)
                SavedTrack(e.key, e.value.title, 'Mosaic Studio'),
              ...?saved?.where((song) => !originalSongs.containsKey(song.id)),
            ];
        final profile = selected;
        final artists = artistMatches;
        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.symmetric(
            horizontal: sideInset(context),
            vertical: 18,
          ),
          children: [
            GlassSegments<int>(
              groupValue: mode,
              children: const {0: Text('Songs'), 1: Text('Artists')},
              onValueChanged: (value) {
                if (value == null || value == mode) return;
                setState(() {
                  reset();
                  mode = value;
                });
                if (field.text.trim().length >= 2) find();
              },
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Field(
                    field,
                    mode == 1 ? 'Artist name or handle' : 'Search songs',
                    maxLength: 100,
                    onSubmit: (_) => find(),
                    onChanged: (_) => setState(reset),
                  ),
                ),
                const SizedBox(width: 10),
                Glass(
                  radius: 28,
                  child: Press(
                    label: 'Search music',
                    onTap: searching ? null : find,
                    child: const Icon(CupertinoIcons.search, color: snow),
                  ),
                ),
              ],
            ),
            ListenableBuilder(
              listenable: playback.changes,
              builder: (_, _) {
                final song = playback.personalTrack;
                if (song == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: Glass(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 3,
                    ),
                    child: LineItem(
                      song.metadata['title'],
                      detail: song.metadata['artist'],
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          StreamBuilder<bool>(
                            stream: playback.playing,
                            initialData: playback.isPlaying,
                            builder: (context, s) => CupertinoButton(
                              onPressed: playback.togglePersonal,
                              padding: EdgeInsets.zero,
                              child: Icon(
                                s.data == true
                                    ? CupertinoIcons.pause_fill
                                    : CupertinoIcons.play_fill,
                                semanticLabel: s.data == true
                                    ? 'Pause'
                                    : 'Play',
                                size: 22,
                              ),
                            ),
                          ),
                          CupertinoButton(
                            onPressed: playback.stopPersonal,
                            padding: EdgeInsets.zero,
                            child: const Icon(
                              CupertinoIcons.stop_fill,
                              semanticLabel: 'Stop',
                              size: 20,
                              color: snow,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            if (loadingSong)
              const Padding(padding: EdgeInsets.all(14), child: GlassSpinner()),
            if (status != null)
              Padding(
                padding: const EdgeInsets.only(top: 18),
                child: Text(status!, style: caption),
              ),
            if (searching)
              const Padding(padding: EdgeInsets.all(24), child: GlassSpinner()),
            if (mode == 1 && profile == null && !searching) ...[
              Section(
                'Artists',
                action: artists == null ? null : 'Clear',
                onTap: () {
                  field.clear();
                  setState(reset);
                },
              ),
              if (artists == null)
                const Empty('Search for an artist to explore their releases.')
              else if (artists.isEmpty)
                const Empty('No artists found. Try a different name.')
              else
                for (final artist in artists)
                  LineItem(
                    artist['name'],
                    leading: ArtistPortrait(artist),
                    detail:
                        '@${artist['handle']}${artist['track_count'] == null ? '' : ' · ${artist['track_count']} tracks'}',
                    trailing: Icon(
                      artist['verified'] == true
                          ? CupertinoIcons.checkmark_seal_fill
                          : CupertinoIcons.chevron_right,
                      color: artist['verified'] == true ? cyan : dim,
                      size: 20,
                    ),
                    onTap: () => showArtist(artist),
                  ),
            ],
            if (profile != null) ...[
              Section(
                'Artist',
                action: 'All results',
                onTap: () {
                  setState(() {
                    generation++;
                    searching = false;
                    selected = null;
                    matches = null;
                    next = null;
                    status = null;
                    rights.clear();
                  });
                },
              ),
              Glass(
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: [
                    ArtistPortrait(profile, size: 96),
                    const SizedBox(height: 12),
                    Text(
                      profile['name'],
                      style: subhead,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '@${profile['handle']}${profile['verified'] == true ? ' · Verified' : ''}',
                      style: caption,
                    ),
                    if (profile['follower_count'] != null)
                      Text(
                        '${profile['follower_count']} followers',
                        style: caption,
                      ),
                    if (profile['bio'] != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          profile['bio'],
                          style: caption,
                          maxLines: 5,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (mode == 0 || profile != null) ...[
              Section(
                profile != null
                    ? 'Releases'
                    : matches == null
                    ? 'Mosaic originals'
                    : 'Search results',
                action: matches == null || profile != null ? null : 'Done',
                onTap: () {
                  field.clear();
                  setState(reset);
                },
              ),
              Text(
                room == null
                    ? 'Tap a song to listen. Save favorites with the heart.'
                    : 'Use + to request music in ${room.title}.',
                style: caption,
              ),
              if (tracks.isEmpty && !searching && next == null)
                const Empty('No public tracks found.'),
              for (final song in tracks) ...[
                if (matches == null &&
                    tracks.indexOf(song) == originalSongs.length)
                  const Section('Saved music'),
                LineItem(
                  song.title,
                  detail: rights[song.id]?['personal_playback_allowed'] == false
                      ? '${song.artist} · Catalog only'
                      : song.artist,
                  onTap:
                      loadingSong ||
                          rights[song.id]?['personal_playback_allowed'] == false
                      ? null
                      : () => listen(song),
                  leading: CustomPaint(
                    painter: RecordArt(song.id.hashCode),
                    size: const Size.square(45),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (room != null &&
                          rights[song.id]?['shared_playback_allowed'] != false)
                        CupertinoButton(
                          padding: EdgeInsets.zero,
                          onPressed: queuing ? null : () => queue(song, room),
                          child: const Icon(
                            CupertinoIcons.add_circled,
                            semanticLabel: 'Request in room',
                            size: 24,
                          ),
                        ),
                      if (saved != null)
                        CupertinoButton(
                          padding: EdgeInsets.zero,
                          onPressed: writing ? null : () => toggle(song),
                          child: saved!.any((e) => e.id == song.id)
                              ? const Icon(
                                  CupertinoIcons.heart_fill,
                                  color: cyan,
                                  semanticLabel: 'Remove from saved music',
                                  size: 23,
                                )
                              : const Icon(
                                  CupertinoIcons.heart,
                                  color: dim,
                                  semanticLabel: 'Save song',
                                  size: 23,
                                ),
                        ),
                    ],
                  ),
                ),
              ],
              if (profile != null && next != null && !searching)
                CupertinoButton(
                  onPressed: () => showArtist(profile, offset: next!),
                  child: Text(status == null ? 'Load more songs' : 'Try again'),
                ),
            ],
          ],
        );
      },
    ),
  );
}

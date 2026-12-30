import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../../core/design.dart';
import '../../core/orbit.dart';
import '../../core/session.dart';
import 'media_gateway.dart';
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
  int generation = 0;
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
    final epoch = ++generation;
    setState(() {
      searching = true;
      status = null;
      matches = null;
    });
    try {
      final result = await ref.read(mediaGateway).search('audius', text);
      if (!mounted || generation != epoch) return;
      setState(
        () => matches = result
            .map(SavedTrack.from)
            .whereType<SavedTrack>()
            .toList(),
      );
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
        final tracks = matches ?? saved ?? const <SavedTrack>[];
        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.symmetric(
            horizontal: sideInset(context),
            vertical: 18,
          ),
          children: [
            Row(
              children: [
                Expanded(
                  child: Field(
                    field,
                    'Song or artist',
                    maxLength: 100,
                    onSubmit: (_) => find(),
                    onChanged: (_) => setState(() {
                      generation++;
                      status = null;
                      matches = null;
                      searching = false;
                    }),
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
            if (!searching) ...[
              Section(
                matches == null ? 'Saved music' : 'Search results',
                action: matches == null ? null : 'Done',
                onTap: () {
                  field.clear();
                  setState(() => matches = null);
                },
              ),
              if (room != null)
                Text(
                  'Request songs in ${room.title}. Playback requires verified rights.',
                  style: caption,
                )
              else
                const Text(
                  'Tap a song to listen where permitted. Hearts save songs on this device.',
                  style: caption,
                ),
              if (tracks.isEmpty && matches != null)
                const Empty('No songs found. Try a different search.'),
              if (matches == null && saved != null && tracks.isEmpty) ...[
                const SizedBox(height: 36),
                const SoundOrbit(height: 194),
                const SizedBox(height: 28),
                const Text(
                  'Find your first favorite',
                  style: subhead,
                  textAlign: TextAlign.center,
                ),
              ],
              for (final song in tracks)
                LineItem(
                  song.title,
                  detail: song.artist,
                  onTap: loadingSong ? null : () => listen(song),
                  leading: CustomPaint(
                    painter: RecordArt(song.id.hashCode),
                    size: const Size.square(45),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (room != null)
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
          ],
        );
      },
    ),
  );
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef RowData = Map<String, dynamic>;

const originalSongs = {
  'mosaic_original_blue': (
    title: 'Blue Hour',
    asset: 'assets/audio/blue.mp3',
    ms: 92000,
  ),
  'mosaic_original_window': (
    title: 'Window Seat',
    asset: 'assets/audio/window.mp3',
    ms: 84000,
  ),
};

List<RowData> originals([String query = '']) => [
  for (final entry in originalSongs.entries)
    if ('${entry.value.title} Mosaic Studio'.toLowerCase().contains(
      query.toLowerCase(),
    ))
      {
        'id': entry.key,
        'title': entry.value.title,
        'artist': {'name': 'Mosaic Studio'},
        'shared_playback_allowed': true,
        'personal_playback_allowed': true,
      },
];

final mediaGateway = Provider((ref) => MediaGateway(Supabase.instance.client));
final roomQueue = StreamProvider.autoDispose.family<List<RowData>, String>(
  (ref, session) => ref.watch(mediaGateway).queue(session),
);
final playbackRules = FutureProvider.autoDispose
    .family<RowData, ({String room, String source})>(
      (ref, key) => ref.watch(mediaGateway).rules(key.room, key.source),
    );

class MediaIssue implements Exception {
  const MediaIssue(this.message);
  final String message;
}

String mediaError(Object error) {
  if (error is MediaIssue) return error.message;
  if (error is FunctionException) {
    final details = error.details;
    final code = details is Map ? details['error'] : null;
    return switch (code) {
      'media_unavailable' =>
        'This track is listed for discovery. Playback rights could not be verified.',
      'waiting_for_votes' =>
        'Your vote is in. More listeners need to vote before this item skips.',
      'refresh_queue' =>
        'The queue changed. Check the latest item and try again.',
      'rate_limited' => 'Too many requests. Try again later.',
      'voice_denied' =>
        'Voice access is unavailable. Check the room rules or wait for your last connection to close.',
      'host_only' ||
      'access_denied' => 'Your room permissions do not allow this action.',
      'disabled' || 'not_configured' => 'This service is not enabled yet.',
      _ => 'The provider could not complete this request.',
    };
  }
  if (error is PostgrestException) {
    return switch (error.message) {
      'speaker_limit' => 'All speaker slots are taken.',
      'queue_full' => 'The queue is full.',
      _ => 'Check your room permissions and try again.',
    };
  }
  return 'Could not connect. Check your connection and try again.';
}

class MediaGateway {
  const MediaGateway(this.db);
  final SupabaseClient db;

  Stream<List<RowData>> queue(String session) => db
      .from('media_queue')
      .stream(primaryKey: ['id'])
      .eq('session_id', session)
      .order('position', ascending: true)
      .map(
        (rows) => rows
            .where(
              (row) =>
                  const {'pending', 'queued', 'playing'}.contains(row['state']),
            )
            .toList(),
      );

  Future<RowData> rules(String room, String source) async {
    final config = await db
        .from('playback_settings')
        .select()
        .eq('room_id', room)
        .eq('provider', source)
        .single();
    final controls = await db.rpc(
      'playback_allowed',
      params: {'r': room, 'source': source},
    );
    return {...config, 'control': controls == true};
  }

  Future<List<RowData>> search(String source, String query) async {
    final data = (await db.functions.invoke(
      'mosaic-media',
      body: {'provider': source, 'query': query},
    )).data;
    return [
      if (source == 'audius') ...originals(query),
      ...(data['items'] as List).cast<RowData>(),
    ];
  }

  Future<List<RowData>> artists(String query) async {
    final data = (await db.functions.invoke(
      'mosaic-media',
      body: {'provider': 'audius', 'kind': 'artist', 'query': query},
    )).data;
    return (data['items'] as List).cast<RowData>();
  }

  Future<({List<RowData> tracks, int? next})> artistPage(
    String id,
    int offset,
  ) async {
    final data = (await db.functions.invoke(
      'mosaic-media',
      body: {
        'provider': 'audius',
        'kind': 'artistTracks',
        'id': id,
        'offset': offset,
      },
    )).data;
    return (
      tracks: (data['items'] as List).cast<RowData>(),
      next: data['next_offset'] as int?,
    );
  }

  Future<ListenGrant> personal(String id) async {
    final actor = db.auth.currentUser?.id;
    if (actor == null) throw const MediaIssue('Sign in to listen.');
    final original = originalSongs[id];
    if (original != null) {
      final now = DateTime.now().toUtc();
      return ListenGrant(
        {
          'personal': true,
          'id': 'personal:$id',
          'media_id': id,
          'offset_ms': 0,
        },
        {
          'artist': 'Mosaic Studio',
          'title': original.title,
          'original': id,
          'duration_ms': original.ms,
          'expires_at': now.add(const Duration(days: 1)).toIso8601String(),
        },
        now,
      );
    }
    final timer = Stopwatch()..start();
    final data = (await db.functions.invoke(
      'mosaic-media',
      body: {'provider': 'audius', 'kind': 'personal', 'id': id},
    )).data;
    if (actor != db.auth.currentUser?.id ||
        data is! Map ||
        data['id'] != id ||
        data['metadata'] is! RowData) {
      throw const MediaIssue('This song is unavailable.');
    }
    final server = DateTime.parse(data['server_now'] as String);
    final grant = ListenGrant(
      {'personal': true, 'id': 'personal:$id', 'media_id': id, 'offset_ms': 0},
      data['metadata'] as RowData,
      server.add(timer.elapsed),
    );
    if (grant.remainingRights <= Duration.zero ||
        grant.duration <= Duration.zero)
      throw const MediaIssue('Listening access has expired.');
    return grant;
  }

  Future<void> request(String session, String source, String id) async {
    final actor = db.auth.currentUser?.id;
    if (actor == null) throw const MediaIssue('Sign in to request music.');
    if (source == 'audius') {
      final response = await db.functions.invoke(
        'mosaic-media',
        body: {'provider': source, 'kind': 'check', 'id': id},
      );
      final data = response.data;
      if (data is! Map ||
          data['id'] != id ||
          data['shared_playback_allowed'] != true ||
          db.auth.currentUser?.id != actor) {
        throw const MediaIssue('This song is unavailable for shared playback.');
      }
    }
    await db.from('media_queue').insert({
      'session_id': session,
      'media_id': id,
      'provider': source,
      'requester_id': actor,
    });
  }

  Future<RowData> command(RowData item, String command, {int? position}) async {
    if (command == 'vote_skip') {
      try {
        await db.from('skip_votes').insert({
          'item_id': item['id'],
          'voter_id': db.auth.currentUser!.id,
        });
      } on PostgrestException catch (e) {
        if (e.code != '23505') rethrow;
      }
    }
    return (await db.functions.invoke(
          'mosaic-playback',
          body: {
            'session_id': item['session_id'],
            'item_id': item['id'],
            'revision': item['revision'],
            'command': command,
            'originals': 1,
            'offset_ms': ?position,
          },
        )).data
        as RowData;
  }

  Future<ListenGrant> listen(RowData item) async {
    final timer = Stopwatch()..start();
    final data = await command(item, 'listen');
    final server = DateTime.parse(data['server_now'] as String);
    // Estimate transit in one direction. Keep elapsed time monotonic after admission.
    return ListenGrant(
      data['item'] as RowData,
      data['metadata'] as RowData,
      server.add(timer.elapsed ~/ 2),
    );
  }
}

class ListenGrant {
  ListenGrant(this.row, this.metadata, this.serverTime);
  final RowData row, metadata;
  final DateTime serverTime;
  final Stopwatch _elapsed = Stopwatch()..start();
  bool get personal => row['personal'] == true;
  bool get playing => personal || row['playing_since'] != null;
  Duration get duration =>
      Duration(milliseconds: metadata['duration_ms'] as int);
  Duration get position {
    final offset = row['offset_ms'] as int;
    final elapsed = playing && !personal
        ? serverTime
              .add(_elapsed.elapsed)
              .difference(DateTime.parse(row['playing_since'] as String))
              .inMilliseconds
        : 0;
    return Duration(
      milliseconds: (offset + elapsed)
          .clamp(0, duration.inMilliseconds)
          .toInt(),
    );
  }

  Duration get remainingRights => DateTime.parse(
    metadata['expires_at'] as String,
  ).difference(serverTime.add(_elapsed.elapsed));
}

final roomPlaylists = FutureProvider.autoDispose.family<List<RowData>, String>((
  ref,
  room,
) async {
  final db = ref.watch(mediaGateway).db;
  return db
      .from('room_playlists')
      .select('id,title,playlist_items(provider,media_id,position)')
      .eq('room_id', room)
      .order('title')
      .limit(100);
});

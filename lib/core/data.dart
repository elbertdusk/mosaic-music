import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef RowData = Map<String, dynamic>;
SupabaseClient get db => Supabase.instance.client;
String get me => db.auth.currentUser!.id;
List<RowData> rows(dynamic data) => List<RowData>.from(data as List);
final directoryProvider = FutureProvider.autoDispose<List<RowData>>(
  (ref) async => rows(await db.rpc('room_directory')),
);
List<RowData> threadPreviews(
  List<RowData> people,
  List<RowData> messages,
  String actor,
) {
  final latest = <String, RowData>{};
  for (final message in messages) {
    final mine = message['sender_id'] == actor;
    if (!mine && message['recipient_id'] != actor) continue;
    final peer = mine ? message['recipient_id'] : message['sender_id'];
    latest.putIfAbsent(peer as String, () => message);
  }
  return people.map((peer) {
    final last = latest[peer['id']];
    if (last == null ||
        peer['last_sent'] == null ||
        DateTime.parse(peer['last_sent']) != DateTime.parse(last['created_at']))
      return peer;
    final prefix = last['sender_id'] == actor ? 'You: ' : '';
    final body = last['expires_at'] != null
        ? 'Disappearing message'
        : last['kind'] == 'text'
        ? String.fromCharCodes(
            (last['body'] as String)
                .replaceAll(RegExp(r'\s+'), ' ')
                .runes
                .take(90),
          )
        : 'Attachment';
    return {...peer, 'preview': '$prefix$body'};
  }).toList();
}

final contactsProvider = FutureProvider.autoDispose<List<RowData>>((ref) async {
  final actor = me;
  final people = rows(await db.rpc('contacts'));
  if (people.every((p) => p['last_sent'] == null)) return people;
  try {
    final recent = await db
        .from('direct_messages')
        .select('sender_id,recipient_id,created_at,body,expires_at,kind')
        .or('sender_id.eq.$actor,recipient_id.eq.$actor')
        .order('created_at', ascending: false)
        .limit(120);
    if (db.auth.currentUser?.id != actor) return [];
    return threadPreviews(people, recent, actor);
  } catch (_) {
    return db.auth.currentUser?.id == actor ? people : <RowData>[];
  }
});
final alertsProvider = FutureProvider.autoDispose<List<RowData>>(
  (ref) async => db
      .from('notifications')
      .select()
      .eq('user_id', me)
      .order('created_at')
      .limit(75),
);
final preferencesProvider = FutureProvider.autoDispose<RowData>(
  (ref) => db.from('preferences').select().eq('user_id', me).single(),
);

class Account {
  const Account(this.id, this.name, this.handle, this.avatar);
  final String id, name, handle;
  final String? avatar;
  static Future<Account?> load() async {
    final user = db.auth.currentUser;
    if (user == null) return null;
    final prefs = await db
        .from('preferences')
        .select('onboarding_complete')
        .eq('user_id', user.id)
        .maybeSingle();
    if (prefs?['onboarding_complete'] != true) return null;
    final p = await db.from('profiles').select().eq('id', user.id).single();
    return Account(user.id, p['display_name'], p['username'], p['avatar_path']);
  }
}

class InboxUpdates {
  InboxUpdates(this.refresh) {
    channel = db.channel('inbox-$me');
    for (final table in [
      'direct_messages',
      'notifications',
      'friendships',
      'message_requests',
      'room_invites',
      'room_signals',
    ]) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (_) {
          if (closed) return;
          timer ??= Timer(const Duration(milliseconds: 160), () {
            timer = null;
            if (!closed) refresh();
          });
        },
      );
    }
    channel.subscribe((status, _) {
      if (closed) return;
      fallback?.cancel();
      if (status == RealtimeSubscribeStatus.subscribed) {
        refresh();
      } else {
        fallback = Timer.periodic(const Duration(seconds: 30), (_) {
          if (!closed) refresh();
        });
      }
    });
  }
  final void Function() refresh;
  bool closed = false;
  Timer? timer, fallback;
  late final RealtimeChannel channel;
  void close() {
    closed = true;
    fallback?.cancel();
    timer?.cancel();
    unawaited(db.removeChannel(channel));
  }
}

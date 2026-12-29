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
final contactsProvider = FutureProvider.autoDispose<List<RowData>>(
  (ref) async => rows(await db.rpc('contacts')),
);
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
          timer?.cancel();
          timer = Timer(const Duration(milliseconds: 160), refresh);
        },
      );
    }
    channel.subscribe();
  }
  final void Function() refresh;
  Timer? timer;
  late final RealtimeChannel channel;
  void close() {
    timer?.cancel();
    unawaited(db.removeChannel(channel));
  }
}

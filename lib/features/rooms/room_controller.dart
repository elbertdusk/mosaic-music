import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/design.dart' show friendly;
import '../../core/session.dart';
import '../media/room_media.dart';

typedef RoomData = Map<String, dynamic>;

final roomProvider = Provider.autoDispose.family<RoomController, String>((
  ref,
  id,
) {
  final controller = RoomController(id, Supabase.instance.client);
  ref.onDispose(controller.dispose);
  return controller;
});

/// The server owns session identity and occupancy. Disposing this view only
/// releases its subscriptions. Only an explicit leave ends participation.
class RoomController extends ChangeNotifier {
  RoomController(this.id, this.client) {
    final filter = PostgresChangeFilter(
      type: PostgresChangeFilterType.eq,
      column: 'room_id',
      value: id,
    );
    _channel = client
        .channel('room:$id')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'room_messages',
          filter: filter,
          callback: (_) => _request('chat'),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'room_signals',
          filter: filter,
          callback: (payload) {
            _request(payload.newRecord['kind'] as String? ?? 'all');
          },
        )
        .subscribe((status, error) {
          if (status == RealtimeSubscribeStatus.subscribed) {
            _request('all');
          }
        });
    _fallback = Timer.periodic(
      const Duration(seconds: 35),
      (_) => _request('all'),
    );
    unawaited(refresh());
  }

  final String id;
  final SupabaseClient client;
  late final RealtimeChannel _channel;
  late final Timer _fallback;
  Timer? _debounce;
  bool _closed = false;
  final _pending = <String>{};
  Future<void>? _loading;
  String get uid => client.auth.currentUser?.id ?? '';
  RoomData? lobby;
  RoomData settings = {};
  RoomData notifications = {};
  List<RoomData> people = [], messages = [], files = [], presentations = [];
  int messageLimit = 80;
  bool initialized = false;
  bool busy = false;
  String? warning;
  String get title => lobby?['title'] as String? ?? 'Room';
  String? get sessionId => lobby?['session_id'] as String?;
  String? get role => lobby?['role'] as String?;
  bool get owner => role == 'owner';
  bool get temporary => lobby?['lifetime'] == 'temporary';
  bool get joined => lobby?['joined'] == true;
  bool get connected =>
      lobby?['connected'] == true && lobby?['restricted'] != true;
  bool get canStart => owner || (!temporary && role == 'admin');
  bool can(String capability) => lobby?['permissions']?[capability] == true;
  String name(String user) => user == uid
      ? 'You'
      : people.where((p) => p['user_id'] == user).firstOrNull?['name']
                as String? ??
            'Room member';

  void _request(String scope) {
    if (_closed) {
      return;
    }
    _pending.add(scope);
    _debounce ??= Timer(const Duration(milliseconds: 180), () {
      _debounce = null;
      unawaited(refresh(scope));
    });
  }

  Future<void> refresh([String scope = 'all']) {
    if (_closed) {
      return Future.value();
    }
    _pending.add(scope);
    return _loading ??= _drain().whenComplete(() => _loading = null);
  }

  Future<void> _drain() async {
    while (!_closed && _pending.isNotEmpty) {
      final scopes = Set<String>.from(_pending);
      _pending.clear();
      bool wants(String name) =>
          scopes.contains('all') || scopes.contains(name);
      try {
        final wasConnected = connected;
        if (wants('people') || wants('settings') || !initialized) {
          lobby =
              await client.rpc('get_room_lobby', params: {'p_room': id})
                  as RoomData?;
          if (_closed) {
            return;
          }
          final previous = activeRoom.value;
          if (previous?.id == id &&
              (!joined ||
                  lobby?['restricted'] == true ||
                  sessionId != previous?.sessionId)) {
            activeRoom.value = null;
            unawaited(
              MediaCoordinator.instance.endSession(previous!.sessionId),
            );
          }
          if (joined &&
              lobby?['restricted'] != true &&
              sessionId != null &&
              (previous == null || previous.id == id)) {
            activeRoom.value = (id: id, title: title, sessionId: sessionId!);
          }
        }
        if (!connected) {
          people = [];
          messages = [];
          files = [];
          presentations = [];
          settings = {};
          notifications = {};
        } else {
          if (!wasConnected || !initialized) {
            scopes.add('all');
          }
          await Future.wait<void>([
            if (wants('people') || wants('settings')) _roster(),
            if (wants('settings')) _settings(),
            if (wants('chat')) _messages(),
            if (wants('files')) _files(),
            if (wants('presentation') || wants('files')) _presentations(),
          ]);
        }
        warning = null;
      } catch (error) {
        warning = friendly(error);
      }
      initialized = true;
      if (!_closed) {
        notifyListeners();
      }
    }
  }

  Future<void> _roster() async {
    final rows = await client.rpc('room_roster', params: {'p_room': id});
    people = (rows as List).cast<RoomData>();
  }

  Future<void> _settings() async {
    settings = await client
        .from('room_settings')
        .select()
        .eq('room_id', id)
        .single();
    notifications =
        await client
            .from('room_notification_preferences')
            .select()
            .eq('room_id', id)
            .eq('user_id', uid)
            .maybeSingle() ??
        {};
  }

  Future<void> _messages() async {
    messages = await client
        .from('room_messages')
        .select(
          'id,sender_id,body,created_at,reply_to,edited_at,removed_at,pinned_at,expires_at,message_reactions(user_id,emoji)',
        )
        .eq('room_id', id)
        .order('created_at', ascending: false)
        .limit(messageLimit);
  }

  Future<void> _files() async {
    files = await client
        .from('room_files')
        .select(
          'id,object_path,uploaded_by,byte_size,media_type,created_at,expires_at',
        )
        .eq('room_id', id)
        .order('created_at', ascending: false)
        .limit(100);
  }

  Future<void> _presentations() async {
    presentations = await client
        .from('file_presentations')
        .select()
        .eq('session_id', sessionId!);
  }

  Future<void> enter() async {
    if (busy) {
      return;
    }
    busy = true;
    notifyListeners();
    try {
      final session = sessionId;
      final action = joined
          ? 'reconnect_room_session'
          : session == null
          ? 'start_room_session'
          : 'enter_room';
      final result = await client.rpc(
        action,
        params: {'p_room': id, if (joined) 'p_session': session},
      );
      if (result is String) {
        activeRoom.value = (id: id, title: title, sessionId: result);
      }
      await refresh();
    } finally {
      busy = false;
      if (!_closed) {
        notifyListeners();
      }
    }
  }

  Future<void> leave(ActiveRoom room) async {
    await client.rpc(
      'leave_room_session',
      params: {'p_room': room.id, 'p_session': room.sessionId},
    );
    if (activeRoom.value?.sessionId == room.sessionId) {
      activeRoom.value = null;
    }
    await MediaCoordinator.instance.endSession(room.sessionId);
  }

  Future<void> post(String body, String? reply) async {
    await client.rpc(
      'post_room_message',
      params: {'p_room': id, 'p_body': body, 'p_reply': reply},
    );
    await refresh('chat');
  }

  Future<void> messageAction(String id, String action, [String? value]) async {
    await client.rpc(
      'room_message_action',
      params: {'p_message': id, 'p_action': action, 'p_value': value},
    );
    await refresh('chat');
  }

  Future<void> typing() async {
    try {
      await client.rpc('set_room_typing', params: {'p_room': id});
    } catch (_) {
      // Typing is ephemeral. Never queue or retry a stale draft signal.
    }
  }

  Future<void> changeSettings(RoomData values) async {
    await client
        .from('room_settings')
        .update(values)
        .eq('room_id', id)
        .select('room_id')
        .single();
    await refresh('settings');
  }

  @override
  void dispose() {
    _closed = true;
    _debounce?.cancel();
    _fallback.cancel();
    unawaited(client.removeChannel(_channel));
    super.dispose();
  }
}

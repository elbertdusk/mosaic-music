import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// Store local UI choices only. Room content must always pass server RLS.
class LocalChoices extends GeneratedDatabase {
  LocalChoices() : super(driftDatabase(name: 'mosaic_choices'));
  @override
  int get schemaVersion => 1;
  @override
  Iterable<TableInfo> get allTables => const [];
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement(
        'CREATE TABLE saved_rooms (account TEXT,room TEXT,PRIMARY KEY(account,room))',
      );
    },
  );
  Future<Set<String>> saved(String user) async {
    final result = await customSelect(
      'SELECT room FROM saved_rooms WHERE account=?',
      variables: [Variable(user)],
    ).get();
    return result.map((r) => r.read<String>('room')).toSet();
  }

  Future<void> setSaved(String user, String room, bool save) => customStatement(
    save
        ? 'INSERT OR IGNORE INTO saved_rooms VALUES(?,?)'
        : 'DELETE FROM saved_rooms WHERE account=? AND room=?',
    [user, room],
  );
}

final localChoices = Provider<LocalChoices>((ref) {
  final db = LocalChoices();
  ref.onDispose(db.close);
  return db;
});
final savedRooms = FutureProvider.autoDispose.family<Set<String>, String>(
  (ref, user) => ref.watch(localChoices).saved(user),
);

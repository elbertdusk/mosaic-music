import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:mosaic/core/data.dart' show threadPreviews;
import 'package:mosaic/features/media/media_gateway.dart';
import 'package:mosaic/features/rooms/join_room.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Room preview accepts an ID or a Mosaic link only', () {
    const id = 'c884cd14-0000-4000-8000-123456789abc';
    expect(parseRoomId(id.toUpperCase()), id);
    expect(parseRoomId(' mosaic://room/$id '), id);
    for (final text in [
      'https://example.org/$id',
      'room name',
      '$id?code=x',
      'mosaic://room/$id/other',
    ]) {
      expect(parseRoomId(text), isNull);
    }
  });
  test('Originals use two bundled assets and match by title', () async {
    expect(originals('blue').single['id'], 'mosaic_original_blue');
    expect(originals('Mosaic').length, 2);
    for (final song in originalSongs.values) {
      expect(
        (await rootBundle.load(song.asset)).lengthInBytes,
        greaterThan(1000000),
      );
    }
  });
  test('Inbox never previews the body of expiring or stale messages', () {
    const stamp = '2026-01-01T00:00:00Z';
    final peer = {'id': 'b', 'last_sent': stamp};
    final dm = {
      'sender_id': 'a',
      'recipient_id': 'b',
      'created_at': stamp,
      'body': 'hello',
      'kind': 'text',
    };
    expect(threadPreviews([peer], [dm], 'a').single['preview'], 'You: hello');
    expect(
      threadPreviews(
        [peer],
        [
          {...dm, 'expires_at': stamp},
        ],
        'a',
      ).single['preview'],
      'You: Disappearing message',
    );
    expect(
      threadPreviews(
        [peer],
        [
          {...dm, 'created_at': '2025-01-01T00:00:00Z'},
        ],
        'a',
      ).single['preview'],
      isNull,
    );
  });
}

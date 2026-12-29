import 'package:flutter_test/flutter_test.dart';
import 'package:mosaic/core/design.dart';
import 'package:mosaic/features/messages/messages.dart';

void main() {
  test('expiry removes messages even before realtime data arrives', () {
    final now = DateTime.utc(2026, 1, 1);
    expect(visibleMessage({}, now), isTrue);
    expect(visibleMessage({'expires_at': now.toIso8601String()}, now), isFalse);
    expect(
      visibleMessage({
        'expires_at': now.add(const Duration(seconds: 1)).toIso8601String(),
      }, now),
      isTrue,
    );
    expect(visibleMessage({'expires_at': 'unknown'}, now), isFalse);
  });
  test('only durable text from the current sender can be forwarded', () {
    final message = {'sender_id': 'a', 'kind': 'text'};
    expect(canForwardText(message, 'a'), isTrue);
    expect(canForwardText(message, 'b'), isFalse);
    for (final key in ['expires_at', 'attachment_ref', 'kind']) {
      expect(canForwardText({...message, key: 'test'}, 'a'), isFalse);
    }
  });
  test('chat themes preserve an outgoing and incoming distinction', () {
    for (final choice in ['system', 'aurora', 'midnight']) {
      expect(bubbleColor(choice, true), isNot(bubbleColor(choice, false)));
    }
    expect(bubbleColor('aurora', true), isNot(bubbleColor('midnight', true)));
    expect(bubbleColor(null, true), bubbleColor('system', true));
  });
}

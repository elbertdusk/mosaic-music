import 'package:flutter/foundation.dart';

typedef ActiveRoom = ({String id, String title, String sessionId});
final activeRoom = ValueNotifier<ActiveRoom?>(null);

import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show Helper;
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';
import '../../core/design.dart';
import '../../core/orbit.dart';
import 'package:native_liquid_glass/native_liquid_glass.dart' as ng;
import 'media_gateway.dart';

part 'music.dart';
part 'voice.dart';
part 'video.dart';
part 'panel.dart';

/// The transport survives tab and route changes. The YouTube player never does.
class MediaCoordinator with WidgetsBindingObserver {
  MediaCoordinator._();
  static final instance = MediaCoordinator._();
  final _voice = _Voice();
  final _music = _Music();
  bool _ready = false;
  Future<void> initialize() async {
    if (_ready) return;
    _ready = true;
    WidgetsBinding.instance.addObserver(this);
    Supabase.instance.client.auth.onAuthStateChange.listen((event) {
      if (event.session == null) {
        unawaited(_voice.leave());
        unawaited(_music.leave());
      }
    });
    await _music.prepare();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      unawaited(_voice.silence());
    }
  }

  Future<void> endSession(String sessionId) async {
    await Future.wait([
      if (_voice.session == sessionId) _voice.leave(),
      if (_music.session == sessionId) _music.leave(),
    ]);
  }
}

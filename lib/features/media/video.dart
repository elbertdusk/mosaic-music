part of 'room_media.dart';

/// Exists only while the media tab is visible in the foreground. The official
/// iframe is pinned above scrolling content, with its own controls unobscured.
class _VideoSurface extends StatefulWidget {
  const _VideoSurface({super.key, required this.grant, required this.follow});
  final ListenGrant grant;
  final bool follow;
  @override
  State<_VideoSurface> createState() => _VideoSurfaceState();
}

class _VideoSurfaceState extends State<_VideoSurface> {
  late final YoutubePlayerController _controller;
  Timer? _sync;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    final grant = widget.grant;
    _controller = YoutubePlayerController.fromVideoId(
      videoId: grant.row['media_id'] as String,
      params: const YoutubePlayerParams(
        showControls: true,
        playsInline: true,
        privacyEnhancedMode: true,
      ),
      autoPlay: grant.playing && grant.position < grant.duration,
      startSeconds: grant.position.inMilliseconds / 1000,
    );
    _sync = Timer.periodic(
      const Duration(seconds: 12),
      (_) => unawaited(_align(false)),
    );
  }

  @override
  void didUpdateWidget(_VideoSurface old) {
    super.didUpdateWidget(old);
    if (old.grant != widget.grant || old.follow != widget.follow)
      unawaited(_align(true));
  }

  Future<void> _align(bool explicit) async {
    if (!widget.follow) return;
    final epoch = ++_epoch;
    try {
      final grant = widget.grant;
      // A local pause stays paused until the user chooses to resync or a
      // fresh server command arrives. Never resume on a lifecycle event.
      if (!explicit && _controller.value.playerState != PlayerState.playing)
        return;
      final current = await _controller.currentTime.timeout(
        const Duration(seconds: 3),
      );
      if (!mounted || epoch != _epoch || !widget.follow) return;
      if (!grant.playing || grant.position >= grant.duration)
        await _controller.pauseVideo();
      if (!mounted || epoch != _epoch || !widget.follow) return;
      final seconds = grant.position.inMilliseconds / 1000;
      if (grant.position < grant.duration &&
          (explicit || (seconds - current).abs() > 1.4)) {
        await _controller.seekTo(seconds: seconds, allowSeekAhead: true);
      }
      if (!mounted || epoch != _epoch || !widget.follow) return;
      if (explicit && grant.playing && grant.position < grant.duration) {
        await _controller.playVideo();
      } else if (!grant.playing) {
        await _controller.pauseVideo();
      }
    } catch (_) {
      // Preserve the official player's error UI. No alternate decoder.
    }
  }

  @override
  void dispose() {
    ++_epoch;
    _sync?.cancel();
    unawaited(_close());
    super.dispose();
  }

  Future<void> _close() async {
    try {
      await _controller.close();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => YoutubePlayer(
    controller: _controller,
    aspectRatio: 16 / 9,
    autoFullScreen: false,
    enableFullScreenOnVerticalDrag: false,
    keepAlive: false,
  );
}

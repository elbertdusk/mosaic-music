import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design.dart';
import '../../core/session.dart';
import '../../core/orbit.dart';
import 'package:native_liquid_glass/native_liquid_glass.dart' as ng;
import '../media/room_media.dart';
import 'room_chat.dart';
import 'room_controller.dart';
import 'room_files.dart';
import 'room_settings.dart';

class RoomScreen extends ConsumerStatefulWidget {
  const RoomScreen({super.key, required this.roomId});
  final String roomId;

  @override
  ConsumerState<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends ConsumerState<RoomScreen> {
  int tab = 0;
  final seen = {0};
  late final AppLifecycleListener lifecycle;
  bool leaving = false;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onResume: () {
        if (mounted) {
          unawaited(ref.read(roomProvider(widget.roomId)).refresh());
        }
      },
    );
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> _leave(RoomController room) async {
    if (leaving || room.sessionId == null) {
      return;
    }
    final session = (
      id: room.id,
      title: room.title,
      sessionId: room.sessionId!,
    );
    final closing = room.owner && room.temporary;
    final accepted = await confirm(
      context,
      closing
          ? 'Close this temporary room for everyone? Its chat and shared files will be removed.'
          : 'Leave this session?',
      closing ? 'Close room' : 'Leave',
    );
    if (!mounted || !accepted) {
      return;
    }
    setState(() => leaving = true);
    await attempt(context, () async {
      await room.leave(session);
      if (mounted) {
        await Navigator.of(context).maybePop();
      }
    });
    if (mounted) {
      setState(() => leaving = false);
    }
  }

  Future<void> _enter(RoomController room) async {
    final other = activeRoom.value;
    if (other != null && other.id != room.id) {
      final agreed = await confirm(
        context,
        'Leave “${other.title}” first? This closes a temporary room you own.',
        'Leave and switch',
      );
      if (!mounted || !agreed) {
        return;
      }
    }
    await attempt(context, () async {
      if (other != null && other.id != room.id) {
        await room.leave(other);
      }
      if (mounted) {
        await room.enter();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final room = ref.watch(roomProvider(widget.roomId));
    final visible = ModalRoute.of(context)?.isCurrent ?? true;
    return GlassPage(
      child: SafeArea(
        child: ListenableBuilder(
          listenable: room,
          builder: (context, _) {
            final sid = room.sessionId;
            final live =
                room.connected &&
                sid != null &&
                (activeRoom.value == null || activeRoom.value!.id == room.id);
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                  child: Row(
                    children: [
                      Glass(
                        radius: 24,
                        child: CupertinoButton(
                          padding: EdgeInsets.zero,
                          onPressed: () => Navigator.of(context).maybePop(),
                          child: Icon(
                            live
                                ? CupertinoIcons.chevron_down
                                : CupertinoIcons.chevron_left,
                            color: snow,
                            semanticLabel: live ? 'Minimize room' : 'Back',
                            size: 20,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              room.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: subhead,
                            ),
                            if (room.lobby != null)
                              Row(
                                children: [
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: sid == null ? dim : mint,
                                    ),
                                    child: const SizedBox.square(dimension: 7),
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      sid == null
                                          ? 'No active session'
                                          : '${room.lobby!['occupancy']} / ${room.lobby!['capacity'] ?? '∞'} here',
                                      style: caption,
                                      maxLines: 1,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                      if (live && nativeGlass)
                        SizedBox(
                          width: 110,
                          child: ng.LiquidGlassToolbar(
                            height: 48,
                            items: [
                              const ng.LiquidGlassToolbarItem(
                                id: 'settings',
                                icon: ng.NativeLiquidGlassIcon.sfSymbol(
                                  'slider.horizontal.3',
                                ),
                              ),
                              ng.LiquidGlassToolbarItem(
                                id: 'leave',
                                enabled: !leaving,
                                tintColor: coral,
                                icon: const ng.NativeLiquidGlassIcon.sfSymbol(
                                  'power',
                                ),
                              ),
                            ],
                            onItemTapped: (id) {
                              if (id == 'settings') _settings(room);
                              if (id == 'leave' && !leaving) _leave(room);
                            },
                          ),
                        )
                      else if (live)
                        Glass(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CupertinoButton(
                                padding: EdgeInsets.zero,
                                onPressed: () => _settings(room),
                                child: const Icon(
                                  CupertinoIcons.slider_horizontal_3,
                                  color: snow,
                                  size: 21,
                                  semanticLabel: 'Room settings',
                                ),
                              ),
                              CupertinoButton(
                                padding: EdgeInsets.zero,
                                onPressed: leaving ? null : () => _leave(room),
                                child: const Icon(
                                  CupertinoIcons.power,
                                  color: coral,
                                  size: 21,
                                  semanticLabel: 'Leave session',
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                if (!room.initialized)
                  const Expanded(child: Center(child: GlassSpinner()))
                else if (room.lobby == null)
                  Expanded(
                    child: Empty(
                      room.warning ??
                          'This room is unavailable. It may be private or closed.',
                      action: () => room.refresh(),
                    ),
                  )
                else if (!live)
                  Expanded(
                    child: _Lobby(
                      room: room,
                      onEnter: () => _enter(room),
                      onLeave: () => _leave(room),
                    ),
                  )
                else ...[
                  if (room.warning != null)
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: () => room.refresh(),
                      child: const Text(
                        'Sync interrupted. Tap to retry.',
                        style: caption,
                      ),
                    ),
                  if (MediaQuery.viewInsetsOf(context).bottom == 0)
                    _RoomTabs(
                      index: tab,
                      onSelect: (i) {
                        FocusManager.instance.primaryFocus?.unfocus();
                        HapticFeedback.selectionClick();
                        setState(() {
                          tab = i;
                          seen.add(i);
                        });
                      },
                    ),
                  Expanded(
                    child: IndexedStack(
                      key: ValueKey(sid),
                      index: tab,
                      sizing: StackFit.expand,
                      children: [
                        RoomChat(room: room),
                        if (seen.contains(1))
                          RoomMediaPanel(
                            roomId: room.id,
                            sessionId: sid,
                            isOwner: room.owner,
                            visible: visible && tab == 1,
                          )
                        else
                          const SizedBox(),
                        if (seen.contains(2))
                          RoomVoicePanel(roomId: room.id, sessionId: sid)
                        else
                          const SizedBox(),
                        if (seen.contains(3))
                          RoomFiles(room: room)
                        else
                          const SizedBox(),
                        if (seen.contains(4))
                          RoomPeople(room: room)
                        else
                          const SizedBox(),
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  void _settings(RoomController room) {
    Navigator.of(
      context,
    ).push(CupertinoPageRoute<void>(builder: (_) => RoomSettings(room: room)));
  }
}

class _Lobby extends StatelessWidget {
  const _Lobby({
    required this.room,
    required this.onEnter,
    required this.onLeave,
  });
  final RoomController room;
  final VoidCallback onEnter, onLeave;
  @override
  Widget build(BuildContext context) {
    final inactive = room.sessionId == null;
    final locked = room.lobby!['restricted'] == true;
    final waiting = inactive && !room.canStart;
    final full =
        !room.joined &&
        room.lobby!['capacity'] != null &&
        room.lobby!['occupancy'] >= room.lobby!['capacity'];
    return CustomScrollView(
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: const EdgeInsets.all(26),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Spacer(),
                Glass(
                  radius: 32,
                  child: SoundOrbit(height: 166, seed: room.id.hashCode),
                ),
                const SizedBox(height: 25),
                Text(
                  room.title,
                  style: heading,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 10),
                Text(
                  '${room.temporary ? 'Temporary' : 'Permanent'}  ·  ${room.lobby!['visibility']}',
                  style: caption,
                ),
                const SizedBox(height: 16),
                Text(
                  locked
                      ? 'Access is temporarily restricted.'
                      : waiting
                      ? 'An owner or admin can start a session here.'
                      : full
                      ? 'Every spot is taken. Check again soon.'
                      : room.temporary && room.owner
                      ? 'Leaving this room will close it for everyone.'
                      : 'Your microphone stays off until you choose to speak.',
                  textAlign: TextAlign.center,
                  style: bodyText,
                ),
                const Spacer(),
                const SizedBox(height: 28),
                if (!locked && !waiting && !full)
                  SizedBox(
                    width: double.infinity,
                    child: Pill(
                      label: room.busy
                          ? 'Connecting…'
                          : room.joined
                          ? 'Reconnect'
                          : inactive
                          ? 'Start session'
                          : 'Join room',
                      onPressed: room.busy ? null : onEnter,
                    ),
                  ),
                CupertinoButton(
                  onPressed: room.joined ? onLeave : () => room.refresh(),
                  child: Text(room.joined ? 'Leave session' : 'Refresh'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _RoomTabs extends StatelessWidget {
  const _RoomTabs({required this.index, required this.onSelect});
  final int index;
  final ValueChanged<int> onSelect;
  static const items = [
    ('Chat', CupertinoIcons.bubble_left_bubble_right),
    ('Media', CupertinoIcons.music_note_2),
    ('Voice', CupertinoIcons.mic),
    ('Files', CupertinoIcons.folder),
    ('People', CupertinoIcons.person_2),
  ];
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
    child: Glass(
      radius: 32,
      blur: 24,
      padding: const EdgeInsets.all(5),
      child: Row(
        children: [
          for (final (i, item) in items.indexed)
            Expanded(
              child: Semantics(
                selected: index == i,
                label: item.$1,
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: () => onSelect(i),
                  child: AnimatedContainer(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    decoration: BoxDecoration(
                      color: index == i
                          ? const Color(0x33FFFFFF)
                          : const Color(0x00000000),
                      borderRadius: BorderRadius.circular(21),
                    ),
                    padding: const EdgeInsets.symmetric(
                      vertical: 9,
                      horizontal: 1,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(item.$2, size: 21, color: index == i ? cyan : dim),
                        const SizedBox(height: 3),
                        Center(
                          child: Text(
                            item.$1,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: index == i ? cyan : dim,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

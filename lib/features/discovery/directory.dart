import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../media/library.dart';
import '../../core/orbit.dart';
import 'package:native_liquid_glass/native_liquid_glass.dart' as ng;
import '../../core/data.dart';
import '../../core/design.dart';
import '../../core/session.dart';
import '../../core/local.dart';

EdgeInsets pageInsets(BuildContext context) => screenInsets(context);
Future<void> openRoom(BuildContext context, String id) async {
  final current = activeRoom.value;
  if (current != null && current.id != id) {
    await notice(
      context,
      'Leave your current room before joining another one.',
    );
    return;
  }
  await context.push('/room/$id');
}

class DirectoryTab extends ConsumerStatefulWidget {
  const DirectoryTab({
    super.key,
    required this.account,
    required this.explore,
    required this.openTab,
  });
  final Account account;
  final bool explore;
  final ValueChanged<int> openTab;
  @override
  ConsumerState<DirectoryTab> createState() => _DirectoryState();
}

class _DirectoryState extends ConsumerState<DirectoryTab> {
  final search = TextEditingController();
  String query = '';
  int mode = 0;
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(directoryProvider);
    final explore = widget.explore;
    void music() => Navigator.of(context).push<void>(
      CupertinoPageRoute(
        builder: (_) => MusicLibrary(account: widget.account.id),
      ),
    );
    final saved =
        ref.watch(savedRooms(widget.account.id)).asData?.value ?? <String>{};
    Widget line(RowData r) => RoomLine(
      r,
      saved: saved.contains(r['id']),
      onPin: () => attempt(context, () async {
        await ref
            .read(localChoices)
            .setSaved(widget.account.id, r['id'], !saved.contains(r['id']));
        if (mounted) ref.invalidate(savedRooms(widget.account.id));
      }),
    );
    final all = data.asData?.value ?? [];
    final filtered = all
        .where(
          (r) =>
              r['title'].toString().toLowerCase().contains(query) &&
              (mode == 0 ||
                  mode == 1 && r['session_id'] != null ||
                  mode == 2 && r['member'] == true ||
                  mode == 3 && saved.contains(r['id'])),
        )
        .toList();
    final yours = [
      ...all.where((r) => saved.contains(r['id'])),
      ...all.where((r) => r['member'] == true && !saved.contains(r['id'])),
    ];
    final live = all.where((r) => r['session_id'] != null).toList();
    final pick = live.firstOrNull ?? yours.firstOrNull ?? all.firstOrNull;
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? 'Good morning'
        : hour < 18
        ? 'Good afternoon'
        : 'Good evening';
    return CustomScrollView(
      key: PageStorageKey(explore ? 'discover' : 'home'),
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: [
        CupertinoSliverRefreshControl(
          onRefresh: () async {
            ref.invalidate(directoryProvider);
            await ref.read(directoryProvider.future);
          },
        ),
        SliverPadding(
          padding: pageInsets(context),
          sliver: SliverList.list(
            children: [
              if (explore) ...[
                Row(
                  children: [
                    const Expanded(child: Text('Explore', style: heading)),
                    Glass(
                      radius: 26,
                      child: Press(
                        label: 'Music',
                        onTap: music,
                        child: const Icon(
                          CupertinoIcons.music_note_2,
                          color: cyan,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${live.length} live now  ·  ${all.length} rooms',
                  style: caption,
                ),
                const SizedBox(height: 20),
                if (nativeGlass)
                  ng.LiquidGlassSearchBar(
                    placeholder: 'Room name or ID',
                    expandable: false,
                    initiallyExpanded: true,
                    tint: cyan,
                    onChanged: (value) =>
                        setState(() => query = value.trim().toLowerCase()),
                    onCancelTap: () => setState(() => query = ''),
                  )
                else
                  Field(
                    search,
                    'Search rooms or paste a room ID',
                    prefix: const Padding(
                      padding: EdgeInsets.only(left: 15),
                      child: Icon(CupertinoIcons.search, color: dim),
                    ),
                    onChanged: (s) =>
                        setState(() => query = s.trim().toLowerCase()),
                  ),
                const SizedBox(height: 16),
                if (RegExp(
                  r'^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$',
                ).hasMatch(query))
                  Pill(
                    label: 'Open room',
                    onPressed: () => openRoom(context, query),
                  ),
                GlassSegments<int>(
                  groupValue: mode,
                  children: const {
                    0: Text('All'),
                    1: Text('Live'),
                    2: Text('Joined'),
                    3: Text('Saved'),
                  },
                  onValueChanged: (v) => setState(() => mode = v ?? 0),
                ),
                const SizedBox(height: 16),
                for (final room in filtered) line(room),
                if (data.hasValue && filtered.isEmpty)
                  Empty(
                    query.isEmpty
                        ? 'There are no rooms here yet.'
                        : 'No rooms match your search.',
                    action: () => widget.openTab(2),
                    label: 'Create a room',
                  ),
              ] else ...[
                Text(
                  '$greeting,',
                  style: caption.copyWith(color: snow, fontSize: 16),
                ),
                const SizedBox(height: 3),
                Text(
                  widget.account.name.split(' ').first,
                  style: heading.copyWith(fontSize: 38),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 23),
                if (data.hasValue)
                  _Spotlight(
                    room: pick,
                    onTap: () => pick == null
                        ? widget.openTab(2)
                        : openRoom(context, pick['id']),
                  ),
                const SizedBox(height: 12),
                _QuickLinks((i) {
                  if (i == 1) {
                    music();
                  } else {
                    widget.openTab(i);
                  }
                }),
                Section(
                  'Your rooms',
                  action: 'See all',
                  onTap: () => widget.openTab(1),
                ),
                for (final room in yours.take(6)) line(room),
                if (data.hasValue && yours.isEmpty)
                  LineItem(
                    'Save your favorites',
                    detail: 'Tap the bookmark on a room in Explore.',
                    leading: const Icon(CupertinoIcons.bookmark, color: cyan),
                    onTap: () => widget.openTab(1),
                  ),
                if (live.length > 1) ...[
                  const Section('Live now'),
                  for (final room in live.skip(1).take(4)) line(room),
                ],
              ],
              if (data.isLoading)
                const Padding(
                  padding: EdgeInsets.all(28),
                  child: GlassSpinner(),
                ),
              if (data.hasError)
                Empty(
                  'Rooms couldn’t be loaded.',
                  action: () => ref.invalidate(directoryProvider),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _QuickLinks extends StatelessWidget {
  const _QuickLinks(this.open);
  final ValueChanged<int> open;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      final vertical =
          box.maxWidth < 306 || MediaQuery.textScalerOf(context).scale(16) > 19;
      if (nativeGlass && !vertical) {
        return ng.LiquidGlassButtonGroup(
          spacing: 12,
          buttons: [
            for (final action in const [
              ('Music', 'music.note', 1),
              ('Find friends', 'person.badge.plus', 3),
            ])
              ng.LiquidGlassButtonData(
                label: action.$1,
                icon: ng.NativeLiquidGlassIcon.sfSymbol(action.$2),
                height: 54,
                width: (box.maxWidth - 12) / 2,
                onPressed: () => open(action.$3),
                foregroundColor: snow,
              ),
          ],
        );
      }
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final action in const [
            ('Music', CupertinoIcons.music_note_2, 1),
            ('Find friends', CupertinoIcons.person_add, 3),
          ])
            SizedBox(
              width: vertical ? box.maxWidth : (box.maxWidth - 12) / 2,
              child: Press(
                onTap: () => open(action.$3),
                child: Glass(
                  radius: 20,
                  blur: 16,
                  padding: const EdgeInsets.symmetric(
                    vertical: 16,
                    horizontal: 6,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(action.$2, color: snow, size: 19),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          action.$1,
                          style: bodyText.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _Spotlight extends StatelessWidget {
  const _Spotlight({this.room, required this.onTap});
  final RowData? room;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final live = room?['session_id'] != null;
    final seed = room?['id']?.hashCode ?? 0;
    final palette = RecordArt.pairs[seed % RecordArt.pairs.length];
    return Press(
      onTap: onTap,
      child: ClipRSuperellipse(
        borderRadius: BorderRadius.circular(32),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomLeft,
              end: Alignment.topRight,
              colors: [
                const Color(0xff0a0d1d),
                Color.lerp(const Color(0xff202039), palette.last, .64)!,
                palette.first,
              ],
            ),
          ),
          child: Stack(
            children: [
              Positioned(
                right: -61,
                top: -56,
                width: 266,
                height: 266,
                child: CustomPaint(painter: RecordArt(seed)),
              ),
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomLeft,
                      end: Alignment.topRight,
                      colors: [
                        Color(0xff040916),
                        Color(0xaa050810),
                        Color(0x00000000),
                      ],
                      stops: [0, .44, .8],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 19, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Glass(
                      radius: 26,
                      blur: 12,
                      tint: const Color(0x44122240),
                      shadow: false,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            live
                                ? CupertinoIcons.dot_radiowaves_left_right
                                : CupertinoIcons.headphones,
                            size: 16,
                            color: live ? auroraMint : snow,
                          ),
                          const SizedBox(width: 7),
                          Flexible(
                            child: Text(
                              room == null
                                  ? 'Your first room'
                                  : live
                                  ? 'Live now'
                                  : 'Spotlight',
                              style: bodyText.copyWith(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 67),
                    Text(
                      room?['title'] ?? 'Bring your people together.',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: heading.copyWith(fontSize: 29, letterSpacing: -1),
                    ),
                    const SizedBox(height: 13),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            room == null
                                ? 'Create a room'
                                : live
                                ? '${room!['occupancy']} here  ·  ${room!['visibility']}'
                                : 'Open room',
                            style: caption.copyWith(color: snow),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Glass(
                          radius: 24,
                          padding: const EdgeInsets.all(11),
                          child: Icon(
                            room == null
                                ? CupertinoIcons.plus
                                : CupertinoIcons.arrow_up_right,
                            color: snow,
                            size: 20,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class RoomLine extends StatelessWidget {
  const RoomLine(
    this.room, {
    super.key,
    required this.saved,
    required this.onPin,
  });
  final bool saved;
  final VoidCallback onPin;
  final RowData room;
  @override
  Widget build(BuildContext context) => LineItem(
    room['title'],
    detail: room['session_id'] == null
        ? 'Session ended'
        : '${room['occupancy']} / ${room['capacity'] ?? '∞'} here  ·  ${room['visibility']}',
    leading: ClipRSuperellipse(
      borderRadius: BorderRadius.circular(17),
      child: CustomPaint(
        painter: RecordArt(room['id'].hashCode),
        size: const Size.square(58),
      ),
    ),
    trailing: CupertinoButton(
      onPressed: onPin,
      padding: EdgeInsets.zero,
      child: Icon(
        saved ? CupertinoIcons.bookmark_fill : CupertinoIcons.bookmark,
        semanticLabel: saved ? 'Remove bookmark' : 'Bookmark room',
        color: saved ? cyan : dim,
        size: 20,
      ),
    ),
    onTap: () => openRoom(context, room['id']),
  );
}

class RoomDraft {
  String title = '',
      capacity = '8',
      lifetime = 'temporary',
      visibility = 'private';
  void reset() {
    title = '';
    capacity = '8';
    lifetime = 'temporary';
    visibility = 'private';
  }
}

class CreateTab extends ConsumerStatefulWidget {
  const CreateTab({super.key, required this.draft});
  final RoomDraft draft;
  @override
  ConsumerState<CreateTab> createState() => _CreateState();
}

class _CreateState extends ConsumerState<CreateTab> {
  late final title = TextEditingController(text: widget.draft.title),
      capacity = TextEditingController(text: widget.draft.capacity);
  String get lifetime => widget.draft.lifetime;
  set lifetime(String value) => widget.draft.lifetime = value;
  String get visibility => widget.draft.visibility;
  set visibility(String value) => widget.draft.visibility = value;
  @override
  void initState() {
    super.initState();
    title.addListener(() => widget.draft.title = title.text);
    capacity.addListener(() => widget.draft.capacity = capacity.text);
  }

  bool busy = false;
  @override
  void dispose() {
    title.dispose();
    capacity.dispose();
    super.dispose();
  }

  Future<void> create() async {
    if (busy) return;
    if (activeRoom.value != null) {
      await notice(
        context,
        'Leave your current room before starting a new one.',
      );
      return;
    }
    final count = int.tryParse(capacity.text);
    if (title.text.trim().isEmpty ||
        count == null ||
        count < 1 ||
        count > 2147483647) {
      await notice(context, 'Give your room a name and a positive capacity.');
      return;
    }
    setState(() => busy = true);
    try {
      final id = await db.rpc(
        'create_mosaic_room',
        params: {
          'p_title': title.text.trim(),
          'p_lifetime': lifetime,
          'p_visibility': visibility,
          'p_capacity': count,
        },
      );
      if (!mounted) return;
      widget.draft.reset();
      ref.invalidate(directoryProvider);
      Navigator.of(context).pop(id as String);
    } catch (e) {
      if (mounted) await notice(context, friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: ListView(
      shrinkWrap: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        20,
        24,
        20,
        36 +
            MediaQuery.viewInsetsOf(context).bottom +
            MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Row(
          children: [
            const Expanded(child: Text('Create a room', style: heading)),
            Press(
              key: const ValueKey('close-create'),
              label: 'Close',
              onTap: busy ? null : () => Navigator.pop(context),
              child: const Center(
                child: Icon(
                  CupertinoIcons.xmark_circle_fill,
                  color: dim,
                  size: 29,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Glass(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    visibility == 'private'
                        ? CupertinoIcons.lock_fill
                        : CupertinoIcons.globe,
                    color: snow,
                    size: 19,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${visibility[0].toUpperCase()}${visibility.substring(1)} · $lifetime',
                      style: bodyText.copyWith(fontSize: 15),
                    ),
                  ),
                ],
              ),
              const SoundOrbit(height: 96),
              Field(
                title,
                'Room name',
                key: const ValueKey('create-title'),
                maxLength: 80,
              ),
            ],
          ),
        ),
        const Section('Lifetime'),
        GlassSegments<String>(
          groupValue: lifetime,
          children: const {
            'temporary': Text('Temporary'),
            'permanent': Text('Permanent'),
          },
          onValueChanged: (v) => setState(() => lifetime = v ?? lifetime),
        ),
        const SizedBox(height: 10),
        Text(
          lifetime == 'temporary'
              ? 'Closes and clears its history when you leave. Minimizing keeps it open.'
              : 'Members and chat stay between sessions. Admins can start sessions too.',
          style: caption,
        ),
        Row(
          children: [
            const Expanded(child: Section('Who can join?')),
            Builder(
              builder: (ctx) => Press(
                label: 'Room visibility help',
                onTap: () => roomHelp(ctx),
                child: const Icon(
                  CupertinoIcons.info_circle,
                  color: snow,
                  size: 21,
                ),
              ),
            ),
          ],
        ),
        for (final entry in const {
          'private': 'Only invited people',
          'unlisted': 'Anyone with the room ID',
          'public': 'Everyone in Explore',
        }.entries)
          LineItem(
            entry.key[0].toUpperCase() + entry.key.substring(1),
            detail: entry.value,
            trailing: Icon(
              visibility == entry.key
                  ? CupertinoIcons.checkmark_circle_fill
                  : CupertinoIcons.circle,
              color: visibility == entry.key ? cyan : dim,
            ),
            onTap: () => setState(() => visibility = entry.key),
          ),
        const Section('Participant limit'),
        Row(
          children: [
            Expanded(
              child: Field(
                capacity,
                'Capacity',
                type: TextInputType.number,
                maxLength: 10,
              ),
            ),
            const SizedBox(width: 12),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: capacity,
              builder: (_, text, _) {
                final count = (int.tryParse(text.text) ?? 1).clamp(
                  1,
                  2147483647,
                );
                void change(num value) =>
                    capacity.text = value.round().toString();
                if (nativeGlass) {
                  return ng.LiquidGlassStepper(
                    value: count.toDouble(),
                    min: 1,
                    max: 2147483647,
                    onChanged: change,
                    color: cyan,
                  );
                }
                return Glass(
                  radius: 24,
                  blur: 14,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Press(
                        label: 'Decrease capacity',
                        onTap: count > 1 ? () => change(count - 1) : null,
                        child: const Icon(
                          CupertinoIcons.minus,
                          color: snow,
                          size: 20,
                        ),
                      ),
                      Press(
                        label: 'Increase capacity',
                        onTap: count < 2147483647
                            ? () => change(count + 1)
                            : null,
                        child: const Icon(
                          CupertinoIcons.plus,
                          color: snow,
                          size: 20,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          'Includes you. Voice and playback may have additional provider limits.',
          style: caption,
        ),
        const SizedBox(height: 26),
        Pill(
          label: busy ? 'Starting…' : 'Start room',
          onPressed: busy ? null : create,
        ),
      ],
    ),
  );
}

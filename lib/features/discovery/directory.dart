import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/brand.dart';
import '../../core/data.dart';
import '../../core/design.dart';
import '../../core/session.dart';
import '../../core/local.dart';

EdgeInsets pageInsets(BuildContext context) =>
    EdgeInsets.fromLTRB(22, MediaQuery.paddingOf(context).top + 84, 22, 180);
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
                  mode == 2 && r['member'] == true),
        )
        .toList();
    final yours = [
      ...all.where((r) => saved.contains(r['id'])),
      ...all.where((r) => r['member'] == true && !saved.contains(r['id'])),
    ];
    final live = all.where((r) => r['session_id'] != null).toList();
    final pick = live.firstOrNull ?? yours.firstOrNull;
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
                const Text('Explore', style: heading),
                const SizedBox(height: 22),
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
                CupertinoSlidingSegmentedControl<int>(
                  groupValue: mode,
                  children: const {
                    0: Text('All'),
                    1: Text('Live'),
                    2: Text('Joined'),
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
                Text('$greeting,', style: caption),
                const SizedBox(height: 3),
                Text(
                  widget.account.name.split(' ').first,
                  style: heading.copyWith(fontSize: 40),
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
                Row(
                  children: [
                    Expanded(
                      child: _Shortcut(
                        'Explore',
                        CupertinoIcons.compass,
                        () => widget.openTab(1),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _Shortcut(
                        'Find friends',
                        CupertinoIcons.person_add,
                        () => widget.openTab(3),
                      ),
                    ),
                  ],
                ),
                Section(
                  'Your rooms',
                  action: 'See all',
                  onTap: () => widget.openTab(1),
                ),
                for (final room in yours.take(6)) line(room),
                if (data.hasValue && yours.isEmpty)
                  const Empty('Rooms you join will appear here.'),
                if (live.length > 1) ...[
                  const Section('Live now'),
                  for (final room in live.skip(1).take(4)) line(room),
                ],
              ],
              if (data.isLoading)
                const Padding(
                  padding: EdgeInsets.all(28),
                  child: CupertinoActivityIndicator(),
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

class _Shortcut extends StatelessWidget {
  const _Shortcut(this.label, this.icon, this.onTap);
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => CupertinoButton(
    color: panel,
    padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 8),
    borderRadius: BorderRadius.circular(20),
    onPressed: onTap,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, color: cyan, size: 20),
        const SizedBox(width: 8),
        Flexible(child: Text(label, style: bodyText.copyWith(fontSize: 15))),
      ],
    ),
  );
}

class _Spotlight extends StatelessWidget {
  const _Spotlight({this.room, required this.onTap});
  final RowData? room;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => CupertinoButton(
    padding: EdgeInsets.zero,
    onPressed: onTap,
    child: ClipRSuperellipse(
      borderRadius: BorderRadius.circular(34),
      child: CustomPaint(
        painter: Atmosphere(room?['id']?.hashCode ?? 19),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(22),
          constraints: const BoxConstraints(minHeight: 235),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    room == null
                        ? CupertinoIcons.waveform
                        : CupertinoIcons.person_2_fill,
                    color: cyan,
                    size: 18,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    room == null
                        ? 'BETTER TOGETHER'
                        : room!['session_id'] == null
                        ? 'YOUR ROOM'
                        : 'LIVE  ·  ${room!['occupancy']} HERE',
                    style: const TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.4,
                      fontWeight: FontWeight.w700,
                      color: snow,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 60),
              Text(
                room?['title'] ?? 'Bring your people\ntogether.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: heading.copyWith(fontSize: 28),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Text(
                    room == null ? 'Create a room' : 'Open room',
                    style: const TextStyle(
                      color: cyan,
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(width: 7),
                  const Icon(CupertinoIcons.arrow_right, color: cyan, size: 16),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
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
        painter: Atmosphere(room['id'].hashCode),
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

class CreateTab extends ConsumerStatefulWidget {
  const CreateTab({super.key, required this.onCreated});
  final VoidCallback onCreated;
  @override
  ConsumerState<CreateTab> createState() => _CreateState();
}

class _CreateState extends ConsumerState<CreateTab> {
  final title = TextEditingController(),
      capacity = TextEditingController(text: '8');
  String lifetime = 'temporary', visibility = 'private';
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
      title.clear();
      ref.invalidate(directoryProvider);
      widget.onCreated();
      await openRoom(context, id);
    } catch (e) {
      if (mounted) await notice(context, friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: pageInsets(context),
    children: [
      const Text('Create a room', style: heading),
      const SizedBox(height: 24),
      Field(title, 'Room name', maxLength: 80),
      const Section('Lifetime'),
      CupertinoSlidingSegmentedControl<String>(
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
      const Section('Who can join?'),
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
      Field(capacity, 'Capacity', type: TextInputType.number, maxLength: 10),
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
  );
}

part of 'profile.dart';

final reviewAccessProvider = FutureProvider.autoDispose<bool>(
  (ref) async => await db.rpc('can_review') == true,
);

class _ReviewQueue extends ConsumerStatefulWidget {
  const _ReviewQueue();
  @override
  ConsumerState<_ReviewQueue> createState() => _ReviewQueueState();
}

class _ReviewQueueState extends ConsumerState<_ReviewQueue> {
  late final AppLifecycleListener lifecycle;
  List<RowData> cases = [];
  bool busy = false, failed = false;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onInactive: clear, onResume: refresh);
    refresh();
  }

  void clear() {
    generation++;
    if (mounted) {
      setState(() {
        cases = [];
        busy = false;
      });
    }
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    final ticket = ++generation;
    setState(() {
      busy = true;
      failed = false;
      cases = [];
    });
    try {
      final loaded = rows(await db.rpc('review_inbox'));
      if (mounted && ticket == generation) setState(() => cases = loaded);
    } catch (_) {
      if (mounted && ticket == generation) {
        ref.invalidate(reviewAccessProvider);
        setState(() => failed = true);
      }
    } finally {
      if (mounted && ticket == generation) setState(() => busy = false);
    }
  }

  Future<void> decide(RowData item) async {
    final ticket = generation;
    final appeal = item['kind'] == 'appeal';
    final options = appeal
        ? const {'upheld': 'Uphold action', 'overturned': 'Overturn action'}
        : const {
            'dismissed': 'Dismiss report',
            'escalated': 'Escalate for investigation',
          };
    final decision = await _choose(
      context,
      appeal ? 'Review appeal' : 'Review report',
      options,
    );
    if (!mounted || ticket != generation || decision == null) return;
    final accepted = await confirm(
      context,
      '${options[decision]}? This decision will be recorded.',
      'Confirm',
    );
    if (!mounted || !accepted || ticket != generation) return;
    setState(() => busy = true);
    await attempt(context, () async {
      await db.rpc(
        'review_case',
        params: {
          'p_kind': item['kind'],
          'p_case': item['case_id'],
          'p_decision': decision,
        },
      );
    });
    if (mounted && ticket == generation) await refresh();
  }

  @override
  Widget build(BuildContext context) => _Screen('Safety review', [
    const Text(
      'Review submitted statements. Escalating a report does not automatically restrict an account.',
      style: caption,
    ),
    if (failed)
      Empty('Review access is unavailable.', action: refresh)
    else if (cases.isEmpty && !busy)
      Empty('No pending cases.', action: refresh),
    for (final item in cases) ...[
      Section(
        '${item['kind'] == 'appeal' ? 'Appeal' : 'Report'} · ${item['subject'].toString().replaceAll('_', ' ')}',
      ),
      Glass(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              DateFormat.yMMMd().add_Hm().format(
                DateTime.parse(item['created_at']).toLocal(),
              ),
              style: caption,
            ),
            const SizedBox(height: 12),
            Text(item['statement'], style: bodyText),
            if (item['reason'] != null) ...[
              const SizedBox(height: 14),
              const Text('Original moderation reason', style: caption),
              Text(item['reason'], style: bodyText),
            ],
            const SizedBox(height: 18),
            Pill(
              label: 'Review decision',
              onPressed: busy ? null : () => decide(item),
            ),
          ],
        ),
      ),
    ],
  ], busy: busy);
}

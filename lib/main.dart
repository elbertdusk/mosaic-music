import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show DefaultMaterialLocalizations;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/brand.dart';
import 'core/data.dart';
import 'core/design.dart';
import 'core/platform.dart';
import 'core/session.dart';
import 'features/account/onboarding.dart';
import 'features/discovery/directory.dart';
import 'features/media/room_media.dart';
import 'features/messages/messages.dart';
import 'features/profile/profile.dart';
import 'features/rooms/room_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final resumeGoogle = await restoreGoogleLaunch();
  SupabaseClient? client;
  try {
    client = await initializePlatform();
  } catch (_) {
    /* Show a safe configuration error in the welcome screen. */
  }
  runApp(
    ProviderScope(
      child: MosaicApp(
        client: client,
        resumeGoogle: resumeGoogle && client != null,
      ),
    ),
  );
}

class MosaicApp extends StatefulWidget {
  const MosaicApp({super.key, this.client, this.resumeGoogle = false});
  final bool resumeGoogle;
  final SupabaseClient? client;
  @override
  State<MosaicApp> createState() => _MosaicAppState();
}

class _MosaicAppState extends State<MosaicApp> {
  late SupabaseClient? connection = widget.client;
  late final returning = connection?.auth.currentSession != null;
  late final router = GoRouter(
    initialLocation: '/',
    overridePlatformDefaultLocation: true,
    redirect: (_, state) =>
        state.uri.path != '/' && connection?.auth.currentUser == null
        ? '/'
        : null,
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => _Gate(
          client: connection,
          returning: returning,
          resumeGoogle: widget.resumeGoogle,
          onConnect: (value) => connection = value,
        ),
      ),
      GoRoute(path: '/notifications', builder: (_, _) => const AlertsScreen()),
      GoRoute(
        path: '/room/:id',
        builder: (_, state) => RoomScreen(roomId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/thread/:peer',
        builder: (_, state) =>
            ThreadScreen(peer: state.pathParameters['peer']!),
      ),
    ],
    errorBuilder: (_, _) => CupertinoPageScaffold(
      child: Center(
        child: CupertinoButton(
          onPressed: goHome,
          child: const Text('Return to Mosaic'),
        ),
      ),
    ),
  );
  void goHome() => router.go('/');
  @override
  void dispose() {
    router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CupertinoApp.router(
    title: 'Mosaic',
    debugShowCheckedModeBanner: false,
    routerConfig: router,
    localizationsDelegates: const [DefaultMaterialLocalizations.delegate],
    theme: const CupertinoThemeData(
      brightness: Brightness.dark,
      primaryColor: cyan,
      scaffoldBackgroundColor: ink,
      barBackgroundColor: Color(0xC0050508),
      textTheme: CupertinoTextThemeData(textStyle: bodyText),
    ),
  );
}

class _Gate extends ConsumerStatefulWidget {
  const _Gate({
    required this.client,
    required this.returning,
    required this.resumeGoogle,
    required this.onConnect,
  });
  final ValueChanged<SupabaseClient> onConnect;
  final SupabaseClient? client;
  final bool returning, resumeGoogle;
  @override
  ConsumerState<_Gate> createState() => _GateState();
}

class _GateState extends ConsumerState<_Gate> {
  Account? account;
  StreamSubscription<AuthState>? sub;
  bool waiting = false, failed = false;
  int generation = 0;
  String? uid;
  Timer? timeout;
  late final AppLifecycleListener lifecycle;
  bool pending = false, starting = false;
  String? loginIssue;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onPause: () => timeout?.cancel(),
      onResume: waitForCallback,
    );
    if (widget.client != null) bind(widget.client!);
    if (widget.resumeGoogle) {
      if (uid == null) {
        pending = true;
        waitForCallback();
      } else {
        unawaited(finishGoogleLaunch());
      }
    }
  }

  void waitForCallback() {
    timeout?.cancel();
    if (!pending || uid != null) return;
    timeout = Timer(const Duration(seconds: 10), () {
      if (!mounted || !pending || uid != null) return;
      endAttempt(
        allowDebugSetup
            ? 'Sign-in did not return to Mosaic. If you saw localhost, add $mosaicCallback to Supabase Redirect URLs, then try again.'
            : 'Sign-in did not finish. Please try again.',
      );
    });
  }

  void endAttempt(String? issue) {
    timeout?.cancel();
    unawaited(finishGoogleLaunch());
    setState(() {
      pending = false;
      loginIssue = issue;
    });
  }

  Future<void> beginGoogle() async {
    if (starting || pending || uid != null) return;
    starting = true;
    try {
      if (sub == null) {
        if (!allowDebugSetup) {
          await notice(
            context,
            'The sign-in configuration is unavailable. Contact the developer.',
          );
          return;
        }
        final client = await requestDevelopmentConnection(context);
        if (!mounted || client == null) return;
        widget.onConnect(client);
        bind(client);
        if (uid != null) {
          setState(() {});
          return;
        }
      }
      setState(() {
        loginIssue = null;
        pending = true;
      });
      if (!await signInWithGoogle()) throw StateError('Unavailable');
      if (mounted &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        waitForCallback();
      }
    } catch (_) {
      if (mounted && uid == null) {
        endAttempt('Could not open Google. Try again.');
      }
    } finally {
      starting = false;
    }
  }

  void bind(SupabaseClient client) {
    uid = client.auth.currentUser?.id;
    if (uid != null) {
      waiting = true;
      unawaited(reload());
    }
    sub = client.auth.onAuthStateChange.listen(
      (state) {
        if (!mounted || state.session?.user.id == uid) return;
        uid = state.session?.user.id;
        timeout?.cancel();
        unawaited(finishGoogleLaunch());
        setState(() {
          pending = false;
          loginIssue = null;
          account = null;
          failed = false;
          waiting = uid != null;
        });
        activeRoom.value = null;
        for (final provider in [
          directoryProvider,
          contactsProvider,
          alertsProvider,
        ]) {
          ref.invalidate(provider);
        }
        ref.invalidate(preferencesProvider);
        if (uid == null) {
          generation++;
          context.go('/');
        } else {
          unawaited(reload());
        }
      },
      onError: (Object _) {
        if (mounted && uid == null) {
          endAttempt('Sign-in could not finish. Please try again.');
        }
      },
    );
  }

  Future<void> reload() async {
    final ticket = ++generation;
    try {
      final loaded = await Account.load();
      if (mounted && ticket == generation) {
        // Do not allocate WebRTC and audio engines on the OAuth return path.
        if (loaded != null) {
          unawaited(
            MediaCoordinator.instance.initialize().catchError((Object _) {}),
          );
        }
        setState(() {
          account = loaded;
          failed = false;
          waiting = false;
        });
      }
    } catch (_) {
      if (mounted && ticket == generation) {
        setState(() {
          waiting = false;
          failed = true;
        });
      }
    }
  }

  Future<void> logout() async {
    final current = activeRoom.value;
    if (current != null) {
      await db.rpc(
        'leave_room_session',
        params: {'p_room': current.id, 'p_session': current.sessionId},
      );
      activeRoom.value = null;
    }
    try {
      await disablePushNotifications();
    } catch (_) {}
    await db.auth.signOut(scope: SignOutScope.local);
  }

  @override
  void dispose() {
    lifecycle.dispose();
    timeout?.cancel();
    sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = account;
    final child = waiting
        ? const Center(child: CupertinoActivityIndicator())
        : failed
        ? Center(child: Empty('We couldn’t load your account.', action: reload))
        : uid == null
        ? Welcome(onSignIn: beginGoogle, pending: pending, issue: loginIssue)
        : a == null
        ? Onboarding(key: ValueKey(uid), onFinish: reload)
        : HomeShell(
            key: ValueKey(a.id),
            account: a,
            onLogout: logout,
            onRefresh: reload,
          );
    return CupertinoPageScaffold(
      backgroundColor: const Color(0xFF000000),
      child: BrandFlight(
        home: a != null,
        returning: widget.returning,
        skipOpening: widget.resumeGoogle,
        child: child,
      ),
    );
  }
}

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({
    super.key,
    required this.account,
    required this.onLogout,
    required this.onRefresh,
  });
  final Account account;
  final Future<void> Function() onLogout, onRefresh;
  @override
  ConsumerState<HomeShell> createState() => _HomeState();
}

class _HomeState extends ConsumerState<HomeShell> {
  int index = 0;
  final seen = {0};
  final offsets = List<double>.filled(5, 0);
  late final InboxUpdates inbox;
  late final StreamSubscription<void> push;
  late final AppLifecycleListener listener;
  Timer? pulse;
  Future<void> presence(bool foreground) async {
    pulse?.cancel();
    if (foreground) {
      pulse = Timer.periodic(const Duration(seconds: 55), (_) {
        if (mounted) {
          ref.invalidate(activityProvider);
          unawaited(presence(true));
        }
      });
    }
    try {
      await db.rpc('set_presence', params: {'p_foreground': foreground});
    } catch (_) {}
  }

  void refresh() {
    if (!mounted) return;
    ref.invalidate(directoryProvider);
    ref.invalidate(contactsProvider);
    ref.invalidate(alertsProvider);
    ref.invalidate(requestsProvider);
  }

  @override
  void initState() {
    super.initState();
    inbox = InboxUpdates(refresh);
    push = pushUpdates.listen((_) => refresh());
    unawaited(presence(true));
    listener = AppLifecycleListener(
      onResume: () {
        refresh();
        unawaited(presence(true));
      },
      onPause: () => unawaited(presence(false)),
    );
  }

  @override
  void dispose() {
    inbox.close();
    push.cancel();
    pulse?.cancel();
    listener.dispose();
    super.dispose();
  }

  void select(int i) {
    if (i == index) return;
    HapticFeedback.selectionClick();
    setState(() {
      seen.add(i);
      index = i;
    });
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.account;
    final unread =
        ref
            .watch(alertsProvider)
            .asData
            ?.value
            .any((row) => row['read_at'] == null) ??
        false;
    final padding = MediaQuery.paddingOf(context);
    final bottom = padding.bottom + 12;
    final blur = (offsets[index] / 90).clamp(0.0, 1.0);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Stack(
      fit: StackFit.expand,
      children: [
        IndexedStack(
          index: index,
          children: [
            for (int i = 0; i < 5; i++)
              if (!seen.contains(i))
                const SizedBox.shrink()
              else
                NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n.depth == 0 &&
                        n.metrics.axis == Axis.vertical &&
                        index == i) {
                      final next = n.metrics.pixels.clamp(0.0, 90.0);
                      if ((offsets[i] - next).abs() > 1) {
                        setState(() => offsets[i] = next);
                      }
                    }
                    return false;
                  },
                  child: switch (i) {
                    0 || 1 => DirectoryTab(
                      account: a,
                      explore: i == 1,
                      openTab: select,
                    ),
                    2 => CreateTab(onCreated: () => select(0)),
                    3 => const MessagesTab(),
                    _ => ProfileTab(
                      account: a,
                      onLogout: widget.onLogout,
                      onRefresh: widget.onRefresh,
                    ),
                  },
                ),
          ],
        ),
        Positioned(
          left: 0,
          top: 0,
          right: 0,
          child: IgnorePointer(
            child: Container(
              height: padding.top + 90,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    ink,
                    ink.withValues(alpha: blur),
                    ink.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 11,
          top: padding.top + 8,
          child: Opacity(
            opacity: blur,
            child: const Glass(
              radius: 24,
              child: SizedBox(width: 68, height: 50),
            ),
          ),
        ),
        Positioned(
          right: 16,
          top: padding.top + 8,
          child: Stack(
            children: [
              Positioned.fill(
                child: Opacity(
                  opacity: blur,
                  child: Glass(
                    radius: 30,
                    blur: blur * 24,
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              Row(
                children: [
                  CupertinoButton(
                    onPressed: () async {
                      final result = await context.push<String>(
                        '/notifications',
                      );
                      if (mounted && result == 'messages') select(3);
                    },
                    padding: const EdgeInsets.all(11),
                    child: Stack(
                      children: [
                        const Icon(
                          CupertinoIcons.bell,
                          size: 24,
                          color: snow,
                          semanticLabel: 'Notifications',
                        ),
                        if (unread)
                          const Positioned(
                            top: 0,
                            right: 1,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: cyan,
                              ),
                              child: SizedBox.square(dimension: 8),
                            ),
                          ),
                      ],
                    ),
                  ),
                  CupertinoButton(
                    onPressed: () => select(4),
                    padding: const EdgeInsets.fromLTRB(6, 7, 10, 7),
                    child: Avatar(a.name, path: a.avatar, size: 34),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (!keyboard) ...[
          Positioned(
            bottom: bottom + 78,
            left: 20,
            right: 20,
            child: ValueListenableBuilder<ActiveRoom?>(
              valueListenable: activeRoom,
              builder: (ctx, r, _) => r == null
                  ? const SizedBox.shrink()
                  : Glass(
                      child: CupertinoButton(
                        onPressed: () => openRoom(context, r.id),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            const Icon(CupertinoIcons.waveform, color: cyan),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                r.title,
                                overflow: TextOverflow.ellipsis,
                                style: bodyText,
                              ),
                            ),
                            const Text('Return'),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
          Positioned(
            left: 18,
            right: 18,
            bottom: bottom,
            child: CenteredNav(index: index, onSelect: select),
          ),
        ],
      ],
    );
  }
}

class CenteredNav extends StatelessWidget {
  const CenteredNav({super.key, required this.index, required this.onSelect});
  final int index;
  final ValueChanged<int> onSelect;
  static const entries = [
    (CupertinoIcons.house_fill, 'Home'),
    (CupertinoIcons.compass, 'Explore'),
    (CupertinoIcons.plus, 'Create Room'),
    (CupertinoIcons.bubble_left_bubble_right_fill, 'Messages'),
    (CupertinoIcons.person_fill, 'Profile'),
  ];
  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: reduced ? 1 : 0, end: 1),
          duration: Duration(milliseconds: reduced ? 0 : 650),
          curve: Curves.easeOutBack,
          builder: (_, v, child) => Transform.translate(
            offset: Offset(0, 75 * (1 - v)),
            child: child,
          ),
          child: Glass(
            radius: 38,
            blur: 25,
            padding: const EdgeInsets.all(6),
            child: LayoutBuilder(
              builder: (_, b) {
                final w = b.maxWidth / 5;
                return SizedBox(
                  height: 54,
                  child: Stack(
                    children: [
                      AnimatedPositioned(
                        duration: Duration(milliseconds: reduced ? 0 : 420),
                        curve: Curves.easeOutBack,
                        left: w * index,
                        top: 1,
                        width: w,
                        height: 52,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(30),
                            color: const Color(0x22FFFFFF),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          for (final (i, e) in entries.indexed)
                            Expanded(
                              child: Semantics(
                                label: e.$2,
                                selected: index == i,
                                button: true,
                                child: CupertinoButton(
                                  padding: EdgeInsets.zero,
                                  onPressed: () => onSelect(i),
                                  child: i == 2
                                      ? Container(
                                          width: 43,
                                          height: 43,
                                          decoration: const BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: cyan,
                                          ),
                                          child: Icon(
                                            e.$1,
                                            size: 25,
                                            color: ink,
                                          ),
                                        )
                                      : Icon(
                                          e.$1,
                                          color: index == i ? cyan : snow,
                                          size: 24,
                                        ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:async';
import 'dart:io' show Platform;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:native_liquid_glass/native_liquid_glass.dart' as ng;
// The plugin reads this inherited theme to configure native tab brightness.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as material show Theme, ThemeData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show DefaultMaterialLocalizations;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/brand.dart';
import 'core/data.dart';
import 'core/design.dart';
import 'core/platform.dart';
import 'core/google_identity.dart';
import 'core/session.dart';
import 'features/account/onboarding.dart';
import 'features/discovery/directory.dart';
import 'features/media/room_media.dart';
import 'features/messages/messages.dart';
import 'features/profile/profile.dart';
import 'features/rooms/room_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(restoreAppearance());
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
    observers: [if (nativeGlass) ng.LiquidGlassNavigatorObserver()],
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

  bool pending = false, starting = false;
  String? loginIssue;

  @override
  void initState() {
    super.initState();
    if (widget.client != null) bind(widget.client!);
    if (widget.resumeGoogle) {
      unawaited(finishGoogleLaunch());
      if (uid == null) {
        loginIssue = 'Account selection was interrupted. Try again.';
      }
    }
  }

  void endAttempt(String? issue) {
    setState(() {
      pending = false;
      loginIssue = issue;
    });
  }

  Future<void> beginGoogle({bool useSavedAccount = false}) async {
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
      if (allowDebugSetup &&
          !validGoogleClient(await configuredGoogleWebClient())) {
        if (!mounted || !await requestGoogleConfiguration(context)) return;
      }
      if (!mounted || uid != null) return;
      setState(() {
        loginIssue = null;
        pending = true;
      });
      await signInWithGoogle(useSavedAccount: useSavedAccount);
    } catch (error) {
      if (mounted && uid == null) {
        endAttempt(googleIssue(error));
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
    await clearGoogleSelection();
  }

  @override
  void dispose() {
    sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = account;
    final child = waiting
        ? const Center(child: GlassSpinner())
        : failed
        ? Center(child: Empty('We couldn’t load your account.', action: reload))
        : uid == null
        ? Welcome(
            onSignIn: () => beginGoogle(),
            onSavedAccount: Platform.isAndroid && loginIssue != null
                ? () => beginGoogle(useSavedAccount: true)
                : null,
            pending: pending,
            issue: loginIssue,
            onConfigure: allowDebugSetup && (sub != null || Platform.isAndroid)
                ? () async {
                    final changed = await requestGoogleConfiguration(context);
                    if (mounted && changed) setState(() => loginIssue = null);
                  }
                : null,
          )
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

  @override
  Widget build(BuildContext context) => HomeLayout(
    account: widget.account,
    onLogout: widget.onLogout,
    onRefresh: widget.onRefresh,
  );
}

class HomeLayout extends ConsumerStatefulWidget {
  const HomeLayout({
    super.key,
    required this.account,
    required this.onLogout,
    required this.onRefresh,
  });
  final Account account;
  final Future<void> Function() onLogout, onRefresh;
  @override
  ConsumerState<HomeLayout> createState() => _HomeLayoutState();
}

class _HomeLayoutState extends ConsumerState<HomeLayout> {
  int index = 0;
  final seen = {0};
  final offsets = List<double>.filled(5, 0);
  void select(int i) {
    if (i == index) return;
    FocusManager.instance.primaryFocus?.unfocus();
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
                TickerMode(
                  enabled: index == i,
                  child: NotificationListener<ScrollNotification>(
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
                    ink.withValues(alpha: .35 + blur * .5),
                    ink.withValues(alpha: blur * .62),
                    ink.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 11 + padding.left,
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
          right: 16 + padding.right,
          top: padding.top + 8,
          child: Stack(
            children: [
              Positioned.fill(
                child: Opacity(
                  opacity: .25 + blur * .75,
                  child: Glass(
                    radius: 30,
                    blur: 10 + blur * 16,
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
                    child: Semantics(
                      label: 'Open profile',
                      child: Avatar(a.name, path: a.avatar, size: 34),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (!keyboard) ...[
          Positioned(
            bottom: bottom + 78,
            left: sideInset(context) + padding.left,
            right: sideInset(context) + padding.right,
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
            left: 20 + padding.left,
            right: 20 + padding.right,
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
          child: nativeGlass
              ? material.Theme(
                  data: material.ThemeData.dark(),
                  child: ng.LiquidGlassTabBar(
                    items: const [
                      ng.LiquidGlassTabItem(
                        label: 'Home',
                        icon: ng.NativeLiquidGlassIcon.sfSymbol('house.fill'),
                      ),
                      ng.LiquidGlassTabItem(
                        label: 'Explore',
                        icon: ng.NativeLiquidGlassIcon.sfSymbol('safari'),
                      ),
                      ng.LiquidGlassTabItem(
                        label: 'Create',
                        icon: ng.NativeLiquidGlassIcon.sfSymbol(
                          'plus.circle.fill',
                        ),
                      ),
                      ng.LiquidGlassTabItem(
                        label: 'Messages',
                        icon: ng.NativeLiquidGlassIcon.sfSymbol(
                          'bubble.left.and.bubble.right.fill',
                        ),
                      ),
                      ng.LiquidGlassTabItem(
                        label: 'Profile',
                        icon: ng.NativeLiquidGlassIcon.sfSymbol('person.fill'),
                      ),
                    ],
                    showLabels: false,
                    selectedItemColor: cyan,
                    currentIndex: index,
                    onTabSelected: onSelect,
                  ),
                )
              : Glass(
                  radius: 34,
                  blur: 30,
                  padding: const EdgeInsets.all(6),
                  child: SizedBox(
                    height: 56,
                    child: LayoutBuilder(
                      builder: (_, box) {
                        final width = box.maxWidth / entries.length;
                        return Stack(
                          children: [
                            ng.SpringBuilder(
                              value: index.toDouble(),
                              spring: ng.LiquidGlassSpring.snappy(
                                duration: const Duration(milliseconds: 380),
                              ),
                              builder: (_, value, child) => Positioned(
                                left: (value * width).clamp(
                                  -3.0,
                                  box.maxWidth - width + 3,
                                ),
                                top: 0,
                                bottom: 0,
                                width: width,
                                child: child!,
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(28),
                                  color: const Color(0x33FFFFFF),
                                  border: Border.all(
                                    color: const Color(0x55FFFFFF),
                                  ),
                                ),
                              ),
                            ),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final (i, e) in entries.indexed)
                                  Expanded(
                                    child: Semantics(
                                      selected: index == i,
                                      child: Press(
                                        haptic: false,
                                        label: e.$2,
                                        onTap: () => onSelect(i),
                                        child: Center(
                                          child: i == 2
                                              ? Container(
                                                  height: 44,
                                                  width: 44,
                                                  decoration:
                                                      const BoxDecoration(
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
                                                  size: 24,
                                                  color: index == i
                                                      ? snow
                                                      : dim,
                                                ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

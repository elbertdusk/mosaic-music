part of 'design.dart';

bool get nativeGlass => ng.NativeLiquidGlassUtils.supportsLiquidGlass;

const auroraBlue = Color(0xFF3D9BFF);
const auroraRose = Color(0xFFFF4D8D);
const auroraMint = Color(0xFF7CFFB2);
const _night = Color(0xFF040816);

/// Device-only appearance. Never include an account identifier in this store.
final atmosphereColor = ValueNotifier<Color>(auroraBlue);
final stillGlass = ValueNotifier<bool>(false);
Future<void> restoreAppearance() async {
  try {
    final prefs = SharedPreferencesAsync();
    final value = await prefs.getInt('glass.hue');
    if (value != null) atmosphereColor.value = Color(value).withAlpha(255);
    stillGlass.value = await prefs.getBool('glass.still') ?? false;
  } catch (_) {
    // The artwork works without persistent preferences.
  }
}

Future<void> saveAppearance(
  BuildContext context, {
  Color? color,
  bool? still,
}) async {
  if (color != null) atmosphereColor.value = color.withAlpha(255);
  if (still != null) stillGlass.value = still;
  try {
    final prefs = SharedPreferencesAsync();
    if (color != null) await prefs.setInt('glass.hue', color.toARGB32());
    if (still != null) await prefs.setBool('glass.still', still);
  } catch (_) {
    if (context.mounted) {
      await notice(context, 'This look will last until you restart Mosaic.');
    }
  }
}

double sideInset(BuildContext context) =>
    math.max(20.0, (MediaQuery.sizeOf(context).width - 660) / 2);
EdgeInsets screenInsets(BuildContext context) {
  final padding = MediaQuery.paddingOf(context);
  final x = sideInset(context);
  return EdgeInsets.fromLTRB(
    x + padding.left,
    padding.top + 82,
    x + padding.right,
    padding.bottom + 176,
  );
}

class AnimatedBackdrop extends StatefulWidget {
  const AnimatedBackdrop({super.key, this.loop = true, this.welcome = false});
  final bool loop, welcome;
  @override
  State<AnimatedBackdrop> createState() => _BackdropState();
}

class _BackdropState extends State<AnimatedBackdrop>
    with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 14),
  );
  late final AppLifecycleListener lifecycle;
  bool reduced = true;
  void sync() {
    if (reduced || stillGlass.value) {
      clock.stop();
      return;
    }
    if (clock.isAnimating) return;
    if (widget.loop) {
      clock.repeat();
    } else if (!clock.isCompleted) {
      clock.forward();
    }
  }

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onPause: () => clock.stop(),
      onResume: sync,
    );
    stillGlass.addListener(sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    reduced =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.highContrastOf(context) ||
        !TickerMode.valuesOf(context).enabled;
    sync();
  }

  @override
  void didUpdateWidget(AnimatedBackdrop old) {
    super.didUpdateWidget(old);
    if (old.loop != widget.loop) {
      clock.stop();
      sync();
    }
  }

  @override
  void dispose() {
    lifecycle.dispose();
    stillGlass.removeListener(sync);
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: IgnorePointer(
      child: ValueListenableBuilder<Color>(
        valueListenable: atmosphereColor,
        builder: (_, tone, _) => CustomPaint(
          painter: _Sky(
            clock,
            tone,
            widget.welcome,
            MediaQuery.highContrastOf(context),
          ),
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
}

class _Sky extends CustomPainter {
  _Sky(this.clock, this.tone, this.welcome, this.highContrast)
    : super(repaint: clock);
  final Animation<double> clock;
  final Color tone;
  final bool welcome, highContrast;
  @override
  void paint(Canvas c, Size size) {
    final rect = Offset.zero & size;
    if (highContrast) {
      c.drawColor(ink, BlendMode.src);
      return;
    }
    final t = clock.value * math.pi * 2;
    final width = size.width, height = size.height;
    final d = math.min(620.0, size.shortestSide);
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: welcome
            ? const [Color(0xFF000000), Color(0xFF070E1B), Color(0xFF000104)]
            : const [Color(0xFF0B101C), _night, Color(0xFF050507)],
      ).createShader(rect);
    c.drawRect(rect, paint);
    void bloom(double x, double y, double r, Color color, double alpha) {
      final p = Offset(x * width, y * height);
      final oval = Rect.fromCircle(center: p, radius: d * r);
      paint.shader = RadialGradient(
        colors: [
          color.withValues(alpha: alpha),
          color.withValues(alpha: alpha * .49),
          color.withValues(alpha: 0),
        ],
        stops: const [0, .46, 1],
      ).createShader(oval);
      c.drawRect(oval, paint);
    }

    final band = welcome ? 0.38 : .24;
    bloom(
      .15 + .22 * math.sin(t),
      band + .07 * math.cos(t),
      .77,
      tone,
      welcome ? .28 : .18,
    );
    bloom(
      .99 - .2 * math.cos(t),
      band + .1 * math.sin(t),
      .61,
      const Color(0xFF8672FF),
      welcome ? .22 : .14,
    );
    bloom(
      .85 + .14 * math.cos(t),
      band - .13 * math.sin(t) - .13,
      .4,
      cyan,
      .08,
    );
    if (!welcome) bloom(.3 + .35 * math.cos(t), .98, .64, tone, .12);
  }

  @override
  bool shouldRepaint(_Sky old) =>
      old.tone != tone ||
      old.welcome != welcome ||
      old.highContrast != highContrast;
}

/// Frosted foreground with a separate optical rim so the glare never washes
/// out labels. Use zero blur on repeated rows and secondary controls.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = 28,
    this.blur = 24,
    this.padding,
    this.tint = const Color(0x33FFFFFF),
    this.shadow = true,
  });
  final Widget child;
  final double radius, blur;
  final EdgeInsetsGeometry? padding;
  final Color tint;
  final bool shadow;
  @override
  Widget build(BuildContext context) {
    final rounding = BorderRadius.circular(radius);
    final opaque = MediaQuery.highContrastOf(context);
    final sigma = opaque ? 0.0 : blur;
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        color: opaque ? panel : null,
        gradient: opaque
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [tint, const Color(0x14FFFFFF)],
              ),
      ),
      child: CustomPaint(
        painter: _Rim(radius, opaque),
        child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: rounding,
        boxShadow: shadow
            ? const [
                BoxShadow(
                  color: Color(0x40000000),
                  blurRadius: 30,
                  offset: Offset(0, 12),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: rounding,
        child: sigma <= 0
            ? surface
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                child: surface,
              ),
      ),
    );
  }
}

class _Rim extends CustomPainter {
  const _Rim(this.radius, this.opaque);
  final double radius;
  final bool opaque;
  @override
  void paint(Canvas c, Size size) {
    if (size.shortestSide < 2) return;
    final rect = Offset.zero & size;
    final path = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xCCFFFFFF),
          Color(0x1CFFFFFF),
          Color(0x11FFFFFF),
          Color(0x99FFFFFF),
        ],
        stops: [0, .35, .65, 1],
      ).createShader(rect);
    if (!opaque) {
      c.drawRRect(
        path,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment(0, -.28),
            colors: [Color(0x24FFFFFF), Color(0x00FFFFFF)],
          ).createShader(rect),
      );
    }
    c.drawRRect(path.deflate(.6), rim);
  }

  @override
  bool shouldRepaint(_Rim old) => old.radius != radius || old.opaque != opaque;
}

class Press extends StatefulWidget {
  const Press({
    super.key,
    required this.child,
    required this.onTap,
    this.label,
    this.haptic = true,
  });
  final Widget child;
  final VoidCallback? onTap;
  final String? label;
  final bool haptic;
  @override
  State<Press> createState() => _PressState();
}

class _PressState extends State<Press> with SingleTickerProviderStateMixin {
  late final scale = AnimationController.unbounded(vsync: this, value: 1);
  bool down = false;
  void press(bool value) {
    if (!mounted || down == value) return;
    down = value;
    if (MediaQuery.disableAnimationsOf(context)) {
      scale.value = 1;
      return;
    }
    scale.animateWith(
      physics.SpringSimulation(
        const physics.SpringDescription(mass: 1, stiffness: 460, damping: 29),
        scale.value,
        value ? .955 : 1,
        scale.velocity,
      ),
    );
  }

  @override
  void dispose() {
    scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return Semantics(
      label: widget.label,
      button: true,
      enabled: enabled,
      child: Listener(
        onPointerDown: enabled ? (_) => press(true) : null,
        onPointerUp: (_) => press(false),
        onPointerCancel: (_) => press(false),
        child: ScaleTransition(
          scale: scale,
          child: CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: enabled
                ? () {
                    if (widget.haptic) HapticFeedback.selectionClick();
                    widget.onTap?.call();
                  }
                : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class Pill extends StatelessWidget {
  const Pill({
    super.key,
    required this.label,
    required this.onPressed,
    this.primary = true,
    this.icon,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final solid = enabled && primary;
    final fg = solid
        ? ink
        : enabled
        ? snow
        : dim;
    if (nativeGlass &&
        icon == null &&
        enabled &&
        MediaQuery.textScalerOf(context).scale(17) < 22) {
      return ng.LiquidGlassButton(
        label: label,
        onPressed: onPressed,
        height: 54,
        tint: primary ? cyan : null,
        foregroundColor: fg,
        style: primary
            ? ng.LiquidGlassButtonStyle.prominentGlass
            : ng.LiquidGlassButtonStyle.glass,
      );
    }
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, color: fg, size: 20),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: bodyText.copyWith(
                color: fg,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    return Press(
      onTap: onPressed,
      child: solid
          ? DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(36),
                color: cyan,
                border: Border.all(color: const Color(0x8CFFFFFF)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x2500D4FF),
                    blurRadius: 22,
                    offset: Offset(0, 5),
                  ),
                ],
              ),
              child: content,
            )
          : Glass(
              radius: 26,
              blur: 12,
              tint: const Color(0x22FFFFFF),
              child: content,
            ),
    );
  }
}

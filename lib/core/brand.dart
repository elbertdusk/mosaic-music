import 'dart:math' as math;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'design.dart';

// The same monogram stays mounted from particle convergence through the header.
class BrandFlight extends StatefulWidget {
  const BrandFlight({
    super.key,
    required this.home,
    required this.returning,
    required this.child,
    this.skipOpening = false,
  });
  final bool home, returning, skipOpening;
  final Widget child;
  @override
  State<BrandFlight> createState() => _BrandFlightState();
}

class _BrandFlightState extends State<BrandFlight>
    with SingleTickerProviderStateMixin {
  // Wait for the first layout and bound progress per frame. A slow GPU or
  // first shader compilation must not skip the entire formation sequence.
  final clock = ValueNotifier<double>(0);
  late final Ticker frames = createTicker(_tick);
  late final AppLifecycleListener lifecycle;
  Duration? last;
  bool started = false, tapped = false;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onPause: _finish);
  }

  void _finish() {
    if (frames.isActive) frames.stop();
    clock.value = 1;
  }

  void _tick(Duration elapsed) {
    final previous = last;
    last = elapsed;
    if (previous == null) return;
    final delta = (elapsed - previous).inMicroseconds.clamp(0, 50000);
    final duration = widget.returning ? 850000 : 2450000;
    final next = (clock.value + delta / duration).clamp(0.0, 1.0);
    if (next >= .56 && !tapped) {
      tapped = true;
      HapticFeedback.lightImpact();
    }
    clock.value = next;
    if (next >= 1) frames.stop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) || widget.skipOpening) {
      started = true;
      _finish();
    }
    if (started) return;
    started = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && clock.value < 1) frames.start();
    });
  }

  @override
  void dispose() {
    lifecycle.dispose();
    frames.dispose();
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    return ColoredBox(
      color: const Color(0xFF000000),
      child: LayoutBuilder(
        builder: (ctx, b) {
          final mid = Offset(b.maxWidth / 2, b.maxHeight * .46);
          return TweenAnimationBuilder<double>(
            tween: Tween(end: widget.home ? 1 : 0),
            duration: Duration(milliseconds: reduced ? 0 : 680),
            curve: Curves.easeInOutCubicEmphasized,
            builder: (_, home, child) => AnimatedBuilder(
              animation: clock,
              child: child,
              builder: (ctx, child) {
                final t = clock.value,
                    drive = Curves.easeInOutCubic.transform(
                      ((t - .56) / .37).clamp(0.0, 1.0),
                    );
                final anchor = Offset.lerp(
                  Offset(mid.dx, safe.top + 57),
                  Offset(45 + safe.left, safe.top + 33),
                  home,
                )!;
                final center = Offset.lerp(mid, anchor, drive)!;
                final size = 142 - (142 - (77 - 35 * home)) * drive;
                final color = Color.lerp(
                  snow,
                  cyan,
                  ((t - .42) * 7).clamp(0.0, 1.0),
                )!;
                final reveal = ((t - .68) / .32).clamp(0.0, 1.0);
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    if (reveal > 0)
                      Opacity(
                        opacity: reveal,
                        child: AnimatedBackdrop(
                          loop: widget.home,
                          welcome: !widget.home,
                        ),
                      ),
                    if (home < 1 && reveal > 0)
                      IgnorePointer(
                        child: Opacity(
                          opacity: reveal * (1 - home),
                          child: const RepaintBoundary(
                            key: ValueKey('welcome-particles'),
                            child: CustomPaint(painter: _WelcomeSky()),
                          ),
                        ),
                      ),
                    IgnorePointer(
                      key: const ValueKey('brand-content'),
                      ignoring: t < .88,
                      child: Opacity(
                        opacity: reveal,
                        child: Transform.translate(
                          offset: Offset(0, (1 - reveal) * 18),
                          child: child,
                        ),
                      ),
                    ),
                    if (t < .59)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: RepaintBoundary(
                            key: const ValueKey('opening-particles'),
                            child: CustomPaint(painter: _Formation(t, mid)),
                          ),
                        ),
                      ),
                    Positioned(
                      left: center.dx - size / 2,
                      top: center.dy - size * .292,
                      width: size,
                      height: size * .584,
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: ((t - .405) * 10).clamp(0, 1),
                          child: SvgPicture.asset(
                            'assets/brand/monogram.svg',
                            colorFilter: ColorFilter.mode(
                              color,
                              BlendMode.srcIn,
                            ),
                            semanticsLabel: 'Mosaic',
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
            child: widget.child,
          );
        },
      ),
    );
  }
}

class _Formation extends CustomPainter {
  _Formation(this.t, this.center);
  final double t;
  final Offset center;
  static final points = List.generate(380, (i) {
    final r = math.Random(i * 71);
    final x = r.nextDouble(), y = r.nextDouble();
    final bar = i % 5;
    final u = switch (bar) {
      0 => x * .17,
      1 => .42 + x * .17,
      2 => .83 + x * .17,
      3 => .42 - .34 * y + x * .16,
      _ => .83 - .33 * y + x * .16,
    };
    return (
      source: Offset(r.nextDouble(), r.nextDouble()),
      destination: Offset((u - .5) * 142, (y - .5) * 82),
      delay: r.nextDouble() * .075,
      size: .9 + r.nextDouble() * 1.25,
    );
  });
  @override
  void paint(Canvas c, Size s) {
    final brush = Paint();
    final halo = Paint();
    final dissolve = ((.59 - t) / .11).clamp(0.0, 1.0);
    for (final p in points) {
      final alpha = ((t - p.delay) / .06).clamp(0.0, 1.0) * dissolve;
      if (alpha == 0) continue;
      final v = ((t - .105 - p.delay) / .315).clamp(0.0, 1.0);
      final from = Offset(p.source.dx * s.width, p.source.dy * s.height);
      final pos = Offset.lerp(
        from,
        center + p.destination,
        Curves.easeInOutCubic.transform(v),
      )!;
      if (p.size > 1.7) {
        halo.color = snow.withValues(alpha: alpha * .12);
        c.drawCircle(pos, p.size * 2.15, halo);
      }
      brush.color = const Color(0xFFFFFFFF).withValues(alpha: alpha);
      c.drawCircle(pos, p.size, brush);
    }
  }

  @override
  bool shouldRepaint(_Formation old) => old.t != t || old.center != center;
}

// No idle ticker. Keep the central copy clear, including in Reduce Motion.
class _WelcomeSky extends CustomPainter {
  const _WelcomeSky();
  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint();
    for (final point in _Formation.points.take(124)) {
      final p = point.source;
      if (p.dx > .08 && p.dx < .92 && p.dy > .31) continue;
      brush.color = snow.withValues(alpha: .16 + point.delay * 6);
      canvas.drawCircle(
        Offset(p.dx * size.width, p.dy * size.height),
        point.size * .65,
        brush,
      );
    }
  }

  @override
  bool shouldRepaint(_WelcomeSky old) => false;
}

class Atmosphere extends CustomPainter {
  const Atmosphere(this.seed);
  final int seed;
  @override
  void paint(Canvas c, Size s) {
    final r = math.Random(seed);
    final base = Offset(s.width * .72, s.height * .54);
    final h = HSVColor.fromAHSV(1, 185 + r.nextDouble() * 55, .77, 1).toColor();
    c.drawRect(
      Offset.zero & s,
      Paint()
        ..shader =
            RadialGradient(
              colors: [h.withValues(alpha: .36), const Color(0xFF10131A)],
            ).createShader(
              Rect.fromCircle(center: base, radius: s.longestSide * .78),
            ),
    );
    c.save();
    c.translate(base.dx, base.dy);
    c.rotate(r.nextDouble() * .68 - .5);
    for (int i = 0; i < 40; i++) {
      final b = i / 40;
      c.drawOval(
        Rect.fromCenter(
          center: Offset(b * 45 - 25, math.sin(b * 3.14) * 12),
          width: 90 + b * 180,
          height: 90 + b * 112,
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .65 + b * .55
          ..color = Color.lerp(
            snow,
            h,
            b,
          )!.withValues(alpha: .42 * (1 - b) + .05),
      );
      c.rotate(.024);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(Atmosphere old) => old.seed != seed;
}

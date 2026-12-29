import 'dart:math' as math;
import 'package:cupertino_ui/cupertino_ui.dart';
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
  });
  final bool home, returning;
  final Widget child;
  @override
  State<BrandFlight> createState() => _BrandFlightState();
}

class _BrandFlightState extends State<BrandFlight>
    with SingleTickerProviderStateMixin {
  late final AnimationController clock = AnimationController(vsync: this);
  bool started = false, tapped = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      clock.value = 1;
      started = true;
    }
    if (!started) {
      started = true;
      clock.duration = Duration(milliseconds: widget.returning ? 850 : 2350);
      clock.addListener(() {
        if (clock.value >= .56 && !tapped) {
          tapped = true;
          HapticFeedback.lightImpact();
        }
      });
      clock.forward();
    }
  }

  @override
  void dispose() {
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
                  Offset(45, safe.top + 33),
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
                    IgnorePointer(
                      ignoring: t < .88,
                      child: Opacity(
                        opacity: reveal,
                        child: Transform.translate(
                          offset: Offset(0, (1 - reveal) * 18),
                          child: child,
                        ),
                      ),
                    ),
                    if (t < .57)
                      RepaintBoundary(
                        child: CustomPaint(painter: _Formation(t, mid)),
                      ),
                    Positioned(
                      left: center.dx - size / 2,
                      top: center.dy - size * .292,
                      width: size,
                      height: size * .584,
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: ((t - .36) * 10).clamp(0, 1),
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
      delay: r.nextDouble() * .12,
      size: .5 + r.nextDouble() * 1.3,
    );
  });
  @override
  void paint(Canvas c, Size s) {
    final brush = Paint();
    for (final p in points) {
      final v = ((t - p.delay) / .35).clamp(0.0, 1.0);
      if (v == 0) continue;
      final from = Offset(p.source.dx * s.width, p.source.dy * s.height);
      final pos = Offset.lerp(
        from,
        center + p.destination,
        Curves.easeInOutCubic.transform(v),
      )!;
      brush.color = snow.withValues(
        alpha: (v * 5).clamp(0.0, 1.0) * ((.55 - t) * 10).clamp(0.0, 1.0),
      );
      c.drawCircle(pos, p.size, brush);
    }
  }

  @override
  bool shouldRepaint(_Formation old) => old.t != t || old.center != center;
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

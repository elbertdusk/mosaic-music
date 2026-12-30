import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart';
import 'package:native_liquid_glass/native_liquid_glass.dart' as ng;
import 'design.dart';

/// An interactive lens over the room record. Both drag and tap stay inside the art.
class SoundOrbit extends StatefulWidget {
  const SoundOrbit({super.key, this.height = 190, this.seed = 0});
  final double height;
  final int seed;
  @override
  State<SoundOrbit> createState() => _OrbitState();
}

class _OrbitState extends State<SoundOrbit> {
  Offset spot = const Offset(.84, .74);
  @override
  Widget build(BuildContext context) => SizedBox(
    height: widget.height,
    child: LayoutBuilder(
      builder: (context, b) {
        final diameter = math.min(
          math.min(widget.height * .35, 82.0),
          b.maxWidth * .42,
        );
        final dx = math.max(1.0, b.maxWidth - diameter - 8),
            dy = math.max(1.0, b.maxHeight - diameter - 8);
        final icon = Icon(
          CupertinoIcons.waveform,
          color: snow,
          size: diameter * .4,
        );
        void move() {
          HapticFeedback.selectionClick();
          setState(
            () => spot = spot.dx > .5
                ? const Offset(.2, .67)
                : const Offset(.78, .27),
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: ValueListenableBuilder<Color>(
                valueListenable: atmosphereColor,
                builder: (context, color, _) => TweenAnimationBuilder<double>(
                  tween: Tween(
                    begin:
                        MediaQuery.disableAnimationsOf(context) ||
                            stillGlass.value
                        ? 0.0
                        : -.32,
                    end: 0,
                  ),
                  duration: const Duration(milliseconds: 1350),
                  curve: Curves.easeOutBack,
                  builder: (c, angle, child) =>
                      Transform.rotate(angle: angle, child: child),
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: RecordArt(widget.seed, accent: color),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 4 + spot.dx * dx,
              top: 4 + spot.dy * dy,
              width: diameter,
              height: diameter,
              child: Semantics(
                label: 'Move glass lens',
                button: true,
                onTap: move,
                child: GestureDetector(
                  key: const ValueKey('sound-lens'),
                  dragStartBehavior: DragStartBehavior.down,
                  excludeFromSemantics: true,
                  onPanUpdate: (event) => setState(
                    () => spot = Offset(
                      (spot.dx + event.delta.dx / dx).clamp(0.0, 1.0),
                      (spot.dy + event.delta.dy / dy).clamp(0.0, 1.0),
                    ),
                  ),
                  child: CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: move,
                    child: nativeGlass
                        ? ng.LiquidGlassContainer(
                            config: const ng.LiquidGlassConfig(
                              shape: ng.LiquidGlassEffectShape.circle,
                              interactive: true,
                            ),
                            width: diameter,
                            height: diameter,
                            child: Center(child: icon),
                          )
                        : Glass(
                            radius: diameter / 2,
                            blur: 10,
                            tint: const Color(0x22FFFFFF),
                            child: SizedBox.square(
                              dimension: diameter,
                              child: DecoratedBox(
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: RadialGradient(
                                    center: Alignment(-.26, -.34),
                                    radius: .71,
                                    colors: [
                                      Color(0x12FFFFFF),
                                      Color(0x14192C65),
                                      Color(0x66202D4F),
                                      Color(0x75FFFFFF),
                                    ],
                                    stops: [0, .64, .85, 1],
                                  ),
                                ),
                                child: icon,
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// Each room keeps its own sleeve colours without fetching remote artwork.
class RecordArt extends CustomPainter {
  const RecordArt(this.seed, {this.accent = auroraBlue});
  final int seed;
  final Color accent;
  static const pairs = [
    [Color(0xff00e5ff), Color(0xff2c50ff)],
    [Color(0xffffb484), Color(0xffed3375)],
    [Color(0xff95ffe7), Color(0xff009e99)],
    [Color(0xffed9eff), Color(0xff5c44ff)],
    [Color(0xffffdf78), Color(0xffff531d)],
  ];

  @override
  void paint(Canvas c, Size size) {
    if (size.isEmpty) return;
    final r = size.shortestSide * .475;
    final center = size.center(Offset.zero);
    final colors = pairs[seed % pairs.length];
    final light = colors.first;
    final dark = seed == 0 ? Color.lerp(accent, colors.last, .5)! : colors.last;
    final rect = Rect.fromCircle(center: center, radius: r);
    final fill = Paint();
    final edge = Paint()..style = PaintingStyle.stroke;
    c.drawShadow(Path()..addOval(rect), const Color(0xff000000), 12, true);
    c.drawCircle(
      center,
      r,
      fill
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [snow, light, dark, const Color(0xff110e23), light],
        ).createShader(rect),
    );
    const obsidian = Color(0xff070814);
    c.drawCircle(
      center,
      r * .989,
      fill
        ..shader = SweepGradient(
          transform: GradientRotation(-.33 + (seed % 11) * .14),
          colors: [
            obsidian,
            const Color(0xff101126),
            dark.withAlpha(175),
            light,
            snow,
            dark,
            const Color(0xff0b1020),
            obsidian,
            const Color(0xff242440),
            obsidian,
            const Color(0xff174281),
            light,
            dark,
            obsidian,
            const Color(0xff2e3045),
            obsidian,
          ],
          stops: const [
            0,
            .10,
            .15,
            .185,
            .19,
            .22,
            .276,
            .34,
            .45,
            .54,
            .61,
            .68,
            .73,
            .81,
            .93,
            1,
          ],
        ).createShader(rect),
    );
    final n = r < 42 ? 9 : 53;
    for (var i = 0; i < n; i++) {
      edge
        ..strokeWidth = r * .005
        ..color = i % 10 == 0
            ? const Color(0x88000009)
            : const Color(0x77030415);
      final ring = r * (.45 + .51 * i / n);
      c.drawCircle(center, ring, edge);
      if (i % 10 == 0 || i.isOdd) {
        c.drawCircle(
          center,
          ring + r * .004,
          edge
            ..strokeWidth = r * .0027
            ..color = const Color(0x44ffffff),
        );
      }
    }
    c.drawCircle(
      center,
      r * .427,
      edge
        ..strokeWidth = r * .009
        ..color = const Color(0x88000000),
    );
    // The label is a stack of curved, offset colour bands under a central spindle.
    c.save();
    c.translate(center.dx, center.dy);
    c.rotate(-.38 + seed % 6 * .37);
    c.scale(r);
    final label = Rect.fromCircle(center: Offset.zero, radius: .385);
    c.clipPath(Path()..addOval(label));
    c.drawRect(
      label,
      fill
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [snow, light, dark, const Color(0xff211165)],
        ).createShader(label),
    );
    for (int i = 0; i < 8; i++) {
      final d = .034 * i;
      final wave = Path()
        ..moveTo(-.45, -.28 + d)
        ..cubicTo(-.04, -.51 + d, -.14, .45 - d, .45, -.19 + d)
        ..lineTo(.45, .45)
        ..lineTo(-.45, .45)
        ..close();
      c.drawPath(
        wave,
        fill
          ..shader = LinearGradient(
            colors: [
              Color.lerp(snow, light, i / 8)!,
              Color.lerp(light, dark, i / 7)!,
              Color.lerp(
                const Color(0xffff7e7a),
                const Color(0xffffdeb0),
                i / 7,
              )!,
            ],
            stops: const [0, .53, 1],
            begin: Alignment.bottomLeft,
            end: Alignment.topRight,
          ).createShader(label),
      );
    }
    c.drawCircle(
      Offset.zero,
      .05,
      fill
        ..shader = null
        ..color = const Color(0x66ffffff),
    );
    c.drawCircle(Offset.zero, .033, fill..color = obsidian);
    c.restore();
  }

  @override
  bool shouldRepaint(RecordArt old) => old.seed != seed || old.accent != accent;
}

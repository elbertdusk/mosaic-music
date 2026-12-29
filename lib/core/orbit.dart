import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart';
import 'package:native_liquid_glass/native_liquid_glass.dart' as ng;
import 'design.dart';

/// A lens over the room sound wave. Both drag and tap stay inside the art.
class SoundOrbit extends StatefulWidget {
  const SoundOrbit({super.key, this.height = 190, this.seed = 0});
  final double height;
  final int seed;
  @override
  State<SoundOrbit> createState() => _OrbitState();
}

class _OrbitState extends State<SoundOrbit> {
  Offset spot = const Offset(.58, .46);
  @override
  Widget build(BuildContext context) => SizedBox(
    height: widget.height,
    child: LayoutBuilder(
      builder: (context, b) {
        final diameter = math.min(
          math.min(widget.height * .59, 96.0),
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
                builder: (_, color, _) =>
                    CustomPaint(painter: _SoundLines(color, widget.seed)),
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

class _SoundLines extends CustomPainter {
  const _SoundLines(this.color, this.seed);
  final int seed;
  final Color color;
  @override
  void paint(Canvas canvas, Size s) {
    if (s.isEmpty) return;
    final rect = Offset.zero & s;
    final a = (seed % 24) / 24 * math.pi;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 40; i++) {
      final row = i / 39;
      final trail = Path();
      for (int j = 0; j <= 90; j++) {
        final x = j / 90;
        final fade = math.sin(x * math.pi);
        final y =
            .52 +
            fade *
                (.24 * math.sin(7 * x - 2 * row + a) +
                    .14 * math.cos(13 * x + row * 2 - a) +
                    .37 * (row - .5));
        if (j == 0) {
          trail.moveTo(0, y * s.height);
        } else {
          trail.lineTo(x * s.width, y * s.height);
        }
      }
      final opacity = .18 + .72 * math.pow(math.cos(row * math.pi), 4);
      pen.strokeWidth = i % 13 == 0 ? 1.45 : .78;
      pen.shader = LinearGradient(
        colors: [
          cyan.withValues(alpha: 0),
          cyan.withValues(alpha: opacity),
          Color.lerp(color, snow, .43)!.withValues(alpha: opacity),
          const Color(0xFFEDB6FF).withValues(alpha: opacity),
          auroraRose.withValues(alpha: 0),
        ],
        stops: const [0, .19, .51, .79, 1],
      ).createShader(rect);
      canvas.drawPath(trail, pen);
    }
  }

  @override
  bool shouldRepaint(_SoundLines old) => old.color != color || old.seed != seed;
}

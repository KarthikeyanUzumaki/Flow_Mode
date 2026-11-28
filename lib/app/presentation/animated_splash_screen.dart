import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// Branded cold-launch splash screen featuring a geometric Logo Construction
/// animation built from the exact Flow Mode launcher icon geometry.
///
/// Total duration: 2100 ms.
/// - 0.00–0.30: Terracotta circular badge enters softly.
/// - 0.10–0.44: Top-left diagonal highlight facet slides into place.
/// - 0.20–0.54: Open focus ring enters from top-right and sweeps its 307° arc.
/// - 0.32–0.58: Checkmark enters from bottom-left and draws into the center.
/// - 0.08–0.58: Whole logo repositions from slightly offset center into place
///              with subtle scaling (`0.92 -> 1.0`).
/// - 0.58–0.70: Very small settling motion once assembled (`1.0 -> 1.018 -> 1.0`).
/// - 0.70–0.87: "Flow Mode" wordmark reveals after settling (fade + slight rise).
/// - 0.87–1.00: Short, clean hold before transitioning to `/today`.
class AnimatedSplashScreen extends ConsumerStatefulWidget {
  const AnimatedSplashScreen({super.key});

  /// Test-only hook so unrelated widget/integration tests can bypass the
  /// splash animation without modifying production cold-launch behavior.
  @visibleForTesting
  static bool skipInTests = false;

  @override
  ConsumerState<AnimatedSplashScreen> createState() =>
      _AnimatedSplashScreenState();
}

class _AnimatedSplashScreenState extends ConsumerState<AnimatedSplashScreen>
    with SingleTickerProviderStateMixin {
  static const Duration _totalDuration = Duration(milliseconds: 2100);
  static const Color _lightBg = Color(0xFFF5F5F3);
  static const Color _darkBg = Color(0xFF151515);
  static const Color _terracotta = Color(0xFFD3432B);
  static const Color _highlight = Color(0xFFE25840);

  late final AnimationController _controller;

  late final Animation<double> _badgeProgress;
  late final Animation<double> _facetProgress;
  late final Animation<double> _ringProgress;
  late final Animation<double> _checkProgress;
  late final Animation<double> _repositionProgress;
  late final Animation<double> _settleProgress;
  late final Animation<double> _titleProgress;

  bool _navigated = false;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: _totalDuration,
    );

    _badgeProgress = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.00, 0.30, curve: Curves.easeOutCubic),
    );
    _facetProgress = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.10, 0.44, curve: Curves.easeOutCubic),
    );
    _ringProgress = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.20, 0.54, curve: Curves.easeOutCubic),
    );
    _checkProgress = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.32, 0.58, curve: Curves.easeOutCubic),
    );
    _repositionProgress = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.08, 0.58, curve: Curves.easeInOutCubic),
    );
    _settleProgress = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.58, 0.70, curve: Curves.easeInOutSine),
    );
    _titleProgress = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.70, 0.87, curve: Curves.easeOutCubic),
    );

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _navigateToToday();
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  void _start() {
    if (!mounted) return;
    final reducedMotion = MediaQuery.of(context).disableAnimations;
    if (AnimatedSplashScreen.skipInTests || reducedMotion) {
      _navigateToToday();
      return;
    }
    _controller.forward();
  }

  void _navigateToToday() {
    if (!mounted || _navigated) return;
    _navigated = true;
    context.go('/today');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = isDark ? _darkBg : _lightBg;
    final titleColor =
        isDark ? const Color(0xFFF5F5F5) : const Color(0xFF202020);

    return Scaffold(
      backgroundColor: backgroundColor,
      body: Center(
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              // Begin slightly lower & smaller (centered before wordmark appears),
              // then reposition smoothly into its final place.
              final repositionDy = 28.0 * (1.0 - _repositionProgress.value);
              final entryScale = 0.92 + 0.08 * _repositionProgress.value;

              // Very small settling motion once assembled & repositioned.
              final settleWave = math.sin(_settleProgress.value * math.pi);
              final settleScale = 1.0 + 0.018 * settleWave;
              final settleDy = -1.5 * settleWave;

              final combinedScale = entryScale * settleScale;

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Transform.translate(
                    offset: Offset(0, repositionDy + settleDy),
                    child: Transform.scale(
                      scale: combinedScale,
                      child: SizedBox(
                        width: 104,
                        height: 104,
                        child: CustomPaint(
                          painter: _LogoConstructionPainter(
                            badgeProgress: _badgeProgress.value,
                            facetProgress: _facetProgress.value,
                            ringProgress: _ringProgress.value,
                            checkProgress: _checkProgress.value,
                            terracotta: _terracotta,
                            highlight: _highlight,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Opacity(
                    opacity: _titleProgress.value,
                    child: Transform.translate(
                      offset: Offset(0, 10 * (1.0 - _titleProgress.value)),
                      child: Text(
                        'Flow Mode',
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.6,
                          color: titleColor,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Paints the Flow Mode launcher icon's exact 108x108 geometric components
/// entering from distinct directions and assembling into the final mark.
class _LogoConstructionPainter extends CustomPainter {
  const _LogoConstructionPainter({
    required this.badgeProgress,
    required this.facetProgress,
    required this.ringProgress,
    required this.checkProgress,
    required this.terracotta,
    required this.highlight,
  });

  final double badgeProgress;
  final double facetProgress;
  final double ringProgress;
  final double checkProgress;
  final Color terracotta;
  final Color highlight;

  // Exact geometry from ic_launcher_foreground.xml (108x108 viewport):
  // Center = (54, 54), Ring radius = 27, Start = (54, 27), End = (32.5, 37.8)
  static const double _viewport = 108.0;
  static const double _center = 54.0;
  static const double _ringRadius = 27.0;
  static const double _strokeWidth = 6.5;
  static const double _ringStartAngle = -math.pi / 2;
  // Clockwise sweep from -pi/2 to atan2(37.8 - 54, 32.5 - 54) (~307°).
  static final double _ringSweepAngle =
      (2 * math.pi) + math.atan2(-16.2, -21.5) - _ringStartAngle;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / _viewport;

    canvas.save();
    canvas.scale(scale, scale);

    // 1. Terracotta circular badge entering softly.
    if (badgeProgress > 0) {
      final badgeDy = 10.0 * (1.0 - badgeProgress);
      canvas.save();
      canvas.translate(0, badgeDy);

      final badgeCircle = Path()
        ..addOval(
          Rect.fromCircle(
            center: const Offset(_center, _center),
            radius: _center,
          ),
        );

      canvas.drawPath(
        badgeCircle,
        Paint()
          ..color = terracotta.withValues(alpha: badgeProgress)
          ..style = PaintingStyle.fill,
      );

      // 2. Top-left diagonal highlight facet entering from top-left,
      // clipped cleanly inside the circular badge.
      if (facetProgress > 0) {
        canvas.save();
        canvas.clipPath(badgeCircle);
        final facetOffset = -18.0 * (1.0 - facetProgress);
        canvas.translate(facetOffset, facetOffset);

        // Exact path from ic_launcher_background.xml:
        // M0,0 L76,0 C58,34 34,58 0,76 Z
        final facetPath = Path()
          ..moveTo(0, 0)
          ..lineTo(76, 0)
          ..cubicTo(58, 34, 34, 58, 0, 76)
          ..close();

        canvas.drawPath(
          facetPath,
          Paint()
            ..color = highlight.withValues(alpha: 0.32 * facetProgress)
            ..style = PaintingStyle.fill,
        );
        canvas.restore();
      }

      canvas.restore();
    }

    // 3. Open focus ring entering from right/top-right while sweeping its arc.
    if (ringProgress > 0) {
      final ringDx = 20.0 * (1.0 - ringProgress);
      final ringDy = -10.0 * (1.0 - ringProgress);
      canvas.save();
      canvas.translate(ringDx, ringDy);

      final ringRect = Rect.fromCircle(
        center: const Offset(_center, _center),
        radius: _ringRadius,
      );
      canvas.drawArc(
        ringRect,
        _ringStartAngle,
        _ringSweepAngle * ringProgress,
        false,
        Paint()
          ..color = Colors.white.withValues(alpha: ringProgress)
          ..strokeWidth = _strokeWidth
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round,
      );
      canvas.restore();
    }

    // 4. Completion checkmark entering from bottom-left while drawing its
    // two strokes: M42.5,54.5 L50.5,62.5 L67.5,45.5
    if (checkProgress > 0) {
      final checkDx = -14.0 * (1.0 - checkProgress);
      final checkDy = 14.0 * (1.0 - checkProgress);
      canvas.save();
      canvas.translate(checkDx, checkDy);

      const p0 = Offset(42.5, 54.5);
      const p1 = Offset(50.5, 62.5);
      const p2 = Offset(67.5, 45.5);

      // Total path length: ~11.31 + ~24.04 = ~35.35; split at ~0.32.
      const split = 0.32;
      final checkPath = Path()..moveTo(p0.dx, p0.dy);
      if (checkProgress <= split) {
        final t = checkProgress / split;
        final current = Offset.lerp(p0, p1, t)!;
        checkPath.lineTo(current.dx, current.dy);
      } else {
        final t = (checkProgress - split) / (1.0 - split);
        final current = Offset.lerp(p1, p2, t)!;
        checkPath
          ..lineTo(p1.dx, p1.dy)
          ..lineTo(current.dx, current.dy);
      }

      canvas.drawPath(
        checkPath,
        Paint()
          ..color = Colors.white.withValues(alpha: checkProgress)
          ..strokeWidth = _strokeWidth
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.restore();
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LogoConstructionPainter oldDelegate) {
    return oldDelegate.badgeProgress != badgeProgress ||
        oldDelegate.facetProgress != facetProgress ||
        oldDelegate.ringProgress != ringProgress ||
        oldDelegate.checkProgress != checkProgress ||
        oldDelegate.terracotta != terracotta ||
        oldDelegate.highlight != highlight;
  }
}

import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Tactile press-in / spring-back micro-interaction wrapper (GPU-composited)
class BouncyTap extends StatefulWidget {
  final Widget child;
  final double scaleFactor;

  const BouncyTap({
    super.key,
    required this.child,
    this.scaleFactor = 0.96,
  });

  @override
  State<BouncyTap> createState() => _BouncyTapState();
}

class _BouncyTapState extends State<BouncyTap>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale;
  Offset? _downPos;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 75),
      reverseDuration: const Duration(milliseconds: 140),
    );
    _scale = Tween<double>(begin: 1.0, end: widget.scaleFactor).animate(
      CurvedAnimation(
        parent: _ctrl,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeOutBack,
      ),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        _downPos = e.position;
        _ctrl.forward();
      },
      onPointerMove: (e) {
        if (_downPos != null && (e.position - _downPos!).distance > 12) {
          _downPos = null;
          _ctrl.reverse();
        }
      },
      onPointerUp: (_) {
        _downPos = null;
        _ctrl.reverse();
      },
      onPointerCancel: (_) {
        _downPos = null;
        _ctrl.reverse();
      },
      child: ScaleTransition(
        scale: _scale,
        child: widget.child,
      ),
    );
  }
}

/// Smooth one-shot fade + slide-up entrance animation for cards & sections
class StaggeredEntrance extends StatefulWidget {
  final Widget child;
  final Duration delay;
  final Duration duration;
  final double slideY;

  const StaggeredEntrance({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.duration = const Duration(milliseconds: 280),
    this.slideY = 0.06,
  });

  @override
  State<StaggeredEntrance> createState() => _StaggeredEntranceState();
}

class _StaggeredEntranceState extends State<StaggeredEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration);
    final curved = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _fade = curved;
    _slide = Tween<Offset>(
      begin: Offset(0, widget.slideY),
      end: Offset.zero,
    ).animate(curved);

    if (widget.delay == Duration.zero) {
      _ctrl.forward();
    } else {
      Future.delayed(widget.delay, () {
        if (mounted) _ctrl.forward();
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _slide,
        child: widget.child,
      ),
    );
  }
}

/// Subtle GPU-composited breathing pulse for status badges & theme pills
class PulseBadge extends StatefulWidget {
  final Widget child;
  final bool active;

  const PulseBadge({
    super.key,
    required this.child,
    this.active = true,
  });

  @override
  State<PulseBadge> createState() => _PulseBadgeState();
}

class _PulseBadgeState extends State<PulseBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    _scale = Tween<double>(begin: 1.0, end: 1.045).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );
    if (widget.active) _ctrl.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant PulseBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_ctrl.isAnimating) {
      _ctrl.repeat(reverse: true);
    } else if (!widget.active && _ctrl.isAnimating) {
      _ctrl.stop();
      _ctrl.value = 0;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ScaleTransition(
        scale: _scale,
        child: widget.child,
      ),
    );
  }
}

/// Animated opening reveal using assets/app_icon.png with GPU-scaled sonar rings
class AnimatedSplashOverlay extends StatefulWidget {
  final Widget child;

  const AnimatedSplashOverlay({super.key, required this.child});

  @override
  State<AnimatedSplashOverlay> createState() => _AnimatedSplashOverlayState();
}

class _AnimatedSplashOverlayState extends State<AnimatedSplashOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    );
    _ctrl.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _finished = true);
      }
    });
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_finished) return widget.child;

    final scheme = Theme.of(context).colorScheme;
    final bg = Theme.of(context).scaffoldBackgroundColor;

    final logoCard = Container(
      width: 108,
      height: 108,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: scheme.primary.withAlpha(110),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withAlpha(85),
            blurRadius: 24,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Image.asset(
        'assets/app_icon.png',
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => Icon(
          Icons.account_balance_wallet,
          size: 52,
          color: scheme.primary,
        ),
      ),
    );

    final titleBlock = Column(
      children: [
        const Text(
          'PocketSplit',
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Auto-Track • Smart Daily Pace • 1-Tap Split',
          style: TextStyle(
            fontSize: 12,
            color: scheme.primary.withAlpha(210),
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );

    return Stack(
      children: [
        widget.child,
        RepaintBoundary(
          child: AnimatedBuilder(
            animation: _ctrl,
            builder: (context, _) {
              final t = _ctrl.value;
              final logoScale = Curves.easeOutBack.transform(
                (t / 0.40).clamp(0.0, 1.0),
              );
              final ringT = Curves.easeOutCubic.transform(
                ((t - 0.10) / 0.62).clamp(0.0, 1.0),
              );
              final textT = Curves.easeOutCubic.transform(
                ((t - 0.25) / 0.34).clamp(0.0, 1.0),
              );
              final exitT = Curves.easeInCubic.transform(
                ((t - 0.78) / 0.22).clamp(0.0, 1.0),
              );

              return IgnorePointer(
                ignoring: exitT > 0.3,
                child: Opacity(
                  opacity: (1.0 - exitT).clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: 1.0 + (0.06 * exitT),
                    child: Material(
                      color: bg,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 190,
                              height: 190,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  if (ringT > 0)
                                    Transform.scale(
                                      scale: 0.55 + (0.45 * ringT),
                                      child: Container(
                                        width: 190,
                                        height: 190,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: scheme.primary.withAlpha(
                                              ((1.0 - ringT) * 140)
                                                  .round()
                                                  .clamp(0, 255),
                                            ),
                                            width: 2.5,
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (ringT > 0.15)
                                    Transform.scale(
                                      scale: 0.5 +
                                          (0.5 * ((ringT - 0.15) / 0.85)),
                                      child: Container(
                                        width: 165,
                                        height: 165,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: scheme.primary.withAlpha(
                                            ((1.0 - ringT) * 42)
                                                .round()
                                                .clamp(0, 255),
                                          ),
                                        ),
                                      ),
                                    ),
                                  Transform.scale(
                                    scale: logoScale,
                                    child: logoCard,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            Opacity(
                              opacity: textT.clamp(0.0, 1.0),
                              child: Transform.translate(
                                offset: Offset(0, 14 * (1 - textT)),
                                child: titleBlock,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Theme-reactive canvas with GPU-composited breathing ambient glow orbs
class AmbientGlowBackground extends StatefulWidget {
  final Color primary;
  final Color accent;
  final Widget child;

  const AmbientGlowBackground({
    super.key,
    required this.primary,
    required this.accent,
    required this.child,
  });

  @override
  State<AmbientGlowBackground> createState() => _AmbientGlowBackgroundState();
}

class _AmbientGlowBackgroundState extends State<AmbientGlowBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = Theme.of(context).scaffoldBackgroundColor;

    final primaryOrb = Container(
      width: 260,
      height: 260,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            widget.primary.withAlpha(36),
            widget.primary.withAlpha(0),
          ],
        ),
      ),
    );

    final accentOrb = Container(
      width: 240,
      height: 240,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            widget.accent.withAlpha(28),
            widget.accent.withAlpha(0),
          ],
        ),
      ),
    );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      color: bg,
      child: Stack(
        children: [
          if (isDark)
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: _ctrl,
                    builder: (context, _) {
                      final drift = math.sin(_ctrl.value * math.pi);
                      return Stack(
                        children: [
                          Positioned(
                            top: -90,
                            right: -70,
                            child: Transform.translate(
                              offset: Offset(-18 * drift, 22 * drift),
                              child: primaryOrb,
                            ),
                          ),
                          Positioned(
                            bottom: 40,
                            left: -90,
                            child: Transform.translate(
                              offset: Offset(16 * drift, -20 * drift),
                              child: accentOrb,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          widget.child,
        ],
      ),
    );
  }
}

/// Periodic crisp diagonal metallic sheen sweeping across the gradient hero card
class ShimmerSweepOverlay extends StatefulWidget {
  final BorderRadius borderRadius;
  final Widget child;

  const ShimmerSweepOverlay({
    super.key,
    required this.borderRadius,
    required this.child,
  });

  @override
  State<ShimmerSweepOverlay> createState() => _ShimmerSweepOverlayState();
}

class _ShimmerSweepOverlayState extends State<ShimmerSweepOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  static final Widget _sheenBar = Align(
    alignment: Alignment.center,
    child: Transform.rotate(
      angle: 0.32,
      child: SizedBox(
        width: 85,
        height: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                Colors.white.withAlpha(0),
                Colors.white.withAlpha(40),
                Colors.white.withAlpha(0),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4200),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: widget.borderRadius,
      child: Stack(
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _ctrl,
                  child: _sheenBar,
                  builder: (context, sheenChild) {
                    if (_ctrl.value > 0.28) return const SizedBox.shrink();
                    final p = Curves.easeInOut.transform(_ctrl.value / 0.28);
                    final x = -1.2 + (2.4 * p);
                    return FractionalTranslation(
                      translation: Offset(x, 0),
                      child: sheenChild,
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Dual-ring GPU-composited sonar dot indicating Auto-Detect is actively listening
class LiveRadarDot extends StatefulWidget {
  final bool active;
  final Color activeColor;

  const LiveRadarDot({
    super.key,
    required this.active,
    this.activeColor = Colors.tealAccent,
  });

  @override
  State<LiveRadarDot> createState() => _LiveRadarDotState();
}

class _LiveRadarDotState extends State<LiveRadarDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale1;
  late final Animation<double> _opacity1;
  late final Animation<double> _scale2;
  late final Animation<double> _opacity2;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
    );
    _scale1 = Tween<double>(begin: 0.36, end: 1.0).animate(
      CurvedAnimation(
        parent: _ctrl,
        curve: const Interval(0.0, 0.85, curve: Curves.easeOutCubic),
      ),
    );
    _opacity1 = Tween<double>(begin: 0.55, end: 0.0).animate(
      CurvedAnimation(
        parent: _ctrl,
        curve: const Interval(0.0, 0.85, curve: Curves.easeOut),
      ),
    );
    _scale2 = Tween<double>(begin: 0.36, end: 1.0).animate(
      CurvedAnimation(
        parent: _ctrl,
        curve: const Interval(0.30, 1.0, curve: Curves.easeOutCubic),
      ),
    );
    _opacity2 = Tween<double>(begin: 0.35, end: 0.0).animate(
      CurvedAnimation(
        parent: _ctrl,
        curve: const Interval(0.30, 1.0, curve: Curves.easeOut),
      ),
    );
    if (widget.active) _ctrl.repeat();
  }

  @override
  void didUpdateWidget(covariant LiveRadarDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_ctrl.isAnimating) {
      _ctrl.repeat();
    } else if (!widget.active && _ctrl.isAnimating) {
      _ctrl.stop();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) {
      return const Icon(Icons.sensors_off, color: Colors.amber, size: 22);
    }

    return RepaintBoundary(
      child: SizedBox(
        width: 28,
        height: 28,
        child: Stack(
          alignment: Alignment.center,
          children: [
            FadeTransition(
              opacity: _opacity1,
              child: ScaleTransition(
                scale: _scale1,
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.activeColor,
                  ),
                ),
              ),
            ),
            FadeTransition(
              opacity: _opacity2,
              child: ScaleTransition(
                scale: _scale2,
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: widget.activeColor, width: 1.5),
                  ),
                ),
              ),
            ),
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.activeColor,
                boxShadow: [
                  BoxShadow(
                    color: widget.activeColor.withAlpha(130),
                    blurRadius: 6,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Crisp directional horizontal slide + fade tab transition
class DirectionalTabTransition extends StatelessWidget {
  final int index;
  final bool goingRight;
  final Widget child;

  const DirectionalTabTransition({
    super.key,
    required this.index,
    required this.goingRight,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 210),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (widgetChild, animation) {
        final isIncoming = widgetChild.key == ValueKey<int>(index);
        final dir = goingRight ? 1.0 : -1.0;
        final beginOffset = isIncoming
            ? Offset(0.04 * dir, 0)
            : Offset(-0.04 * dir, 0);

        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: beginOffset,
              end: Offset.zero,
            ).animate(animation),
            child: widgetChild,
          ),
        );
      },
      child: RepaintBoundary(
        key: ValueKey<int>(index),
        child: child,
      ),
    );
  }
}

class FloatingNavItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;

  const FloatingNavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
  });
}

/// Sleek floating pill bottom navigation bar with a gliding active indicator
class FloatingGlassNavBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;
  final List<FloatingNavItem> items;
  final Color borderColor;
  final double radius;

  const FloatingGlassNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    required this.items,
    required this.borderColor,
    required this.radius,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final inactiveColor = scheme.onSurface.withAlpha(155);
    final clampedRadius = math.max(12.0, math.min(radius + 8, 28.0));
    final safeIndex = currentIndex.clamp(0, items.length - 1);
    final alignX = items.length == 1
        ? 0.0
        : -1.0 + (2.0 * safeIndex / (items.length - 1));

    return RepaintBoundary(
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            height: 64,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(clampedRadius),
              border: Border.all(color: borderColor, width: 1.2),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withAlpha(70),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
                BoxShadow(
                  color: scheme.primary.withAlpha(24),
                  blurRadius: 14,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Stack(
              children: [
                AnimatedAlign(
                  alignment: Alignment(alignX, 0),
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  child: FractionallySizedBox(
                    widthFactor: 1 / items.length,
                    heightFactor: 1.0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.primary.withAlpha(40),
                        borderRadius:
                            BorderRadius.circular(clampedRadius - 6),
                        border: Border.all(
                          color: scheme.primary.withAlpha(90),
                          width: 1,
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  children: List.generate(items.length, (i) {
                    final item = items[i];
                    final selected = i == safeIndex;
                    return Expanded(
                      child: BouncyTap(
                        scaleFactor: 0.92,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onTap(i),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              AnimatedScale(
                                scale: selected ? 1.12 : 0.96,
                                duration: const Duration(milliseconds: 200),
                                curve: Curves.easeOutBack,
                                child: Icon(
                                  selected ? item.activeIcon : item.icon,
                                  size: 22,
                                  color: selected
                                      ? scheme.primary
                                      : inactiveColor,
                                ),
                              ),
                              const SizedBox(height: 2),
                              AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 180),
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: selected
                                      ? scheme.primary
                                      : inactiveColor,
                                ),
                                child: Text(item.label),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// GPU-composited breathing glow around the Log Spend button (no per-frame blur)
class PulsingFabWrapper extends StatefulWidget {
  final Color glowColor;
  final double radius;
  final Widget child;

  const PulsingFabWrapper({
    super.key,
    required this.glowColor,
    required this.radius,
    required this.child,
  });

  @override
  State<PulsingFabWrapper> createState() => _PulsingFabWrapperState();
}

class _PulsingFabWrapperState extends State<PulsingFabWrapper>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _glowOpacity;
  late final Animation<double> _glowScale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    )..repeat(reverse: true);
    final curved = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut);
    _glowOpacity = Tween<double>(begin: 0.42, end: 1.0).animate(curved);
    _glowScale = Tween<double>(begin: 0.98, end: 1.04).animate(curved);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: BouncyTap(
        scaleFactor: 0.93,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: ScaleTransition(
                  scale: _glowScale,
                  child: FadeTransition(
                    opacity: _glowOpacity,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(widget.radius),
                        boxShadow: [
                          BoxShadow(
                            color: widget.glowColor.withAlpha(130),
                            blurRadius: 18,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            widget.child,
          ],
        ),
      ),
    );
  }
}

class BurstEvent {
  final int id;
  final String label;
  final Color color;
  final IconData icon;

  const BurstEvent({
    required this.id,
    required this.label,
    required this.color,
    required this.icon,
  });
}

/// Non-blocking particle burst + floating pill shown when logging or settling
class CelebrationBurstLayer extends StatefulWidget {
  final BurstEvent? event;

  const CelebrationBurstLayer({super.key, required this.event});

  @override
  State<CelebrationBurstLayer> createState() => _CelebrationBurstLayerState();
}

class _CelebrationBurstLayerState extends State<CelebrationBurstLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  BurstEvent? _active;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1050),
    );
  }

  @override
  void didUpdateWidget(covariant CelebrationBurstLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.event != null && widget.event?.id != oldWidget.event?.id) {
      _active = widget.event;
      _ctrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            if (_active == null || _ctrl.value == 0 || _ctrl.value >= 1.0) {
              return const SizedBox.shrink();
            }
            final t = _ctrl.value;
            final badgeIn =
                Curves.easeOutBack.transform((t / 0.28).clamp(0.0, 1.0));
            final fadeOut = t > 0.72 ? (1.0 - ((t - 0.72) / 0.28)) : 1.0;

            return Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _ParticleBurstPainter(
                      progress: t,
                      color: _active!.color,
                    ),
                  ),
                ),
                Opacity(
                  opacity: fadeOut.clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset:
                        Offset(0, -18 - (46 * Curves.easeOutCubic.transform(t))),
                    child: Transform.scale(
                      scale: 0.7 + (0.3 * badgeIn),
                      child: Material(
                        type: MaterialType.transparency,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surface,
                            borderRadius: BorderRadius.circular(30),
                            border: Border.all(
                              color: _active!.color.withAlpha(200),
                              width: 1.8,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: _active!.color.withAlpha(110),
                                blurRadius: 20,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _active!.icon,
                                color: _active!.color,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _active!.label,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                ),
                              ),
                            ],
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
      ),
    );
  }
}

class _ParticleBurstPainter extends CustomPainter {
  final double progress;
  final Color color;

  _ParticleBurstPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.46);
    final eased = Curves.easeOutCubic.transform(progress);
    final alpha = ((1.0 - progress) * 230).round().clamp(0, 255);

    if (progress < 0.7) {
      final ringT = progress / 0.7;
      final ringPaint = Paint()
        ..color = color.withAlpha(((1.0 - ringT) * 140).round().clamp(0, 255))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0 * (1.0 - ringT);
      canvas.drawCircle(
        center,
        18 + (105 * Curves.easeOut.transform(ringT)),
        ringPaint,
      );
    }

    if (progress > 0.12 && progress < 0.82) {
      final ring2T = (progress - 0.12) / 0.7;
      final ring2Paint = Paint()
        ..color = Colors.white.withAlpha(((1.0 - ring2T) * 90).round().clamp(0, 255))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6 * (1.0 - ring2T);
      canvas.drawCircle(
        center,
        12 + (78 * Curves.easeOut.transform(ring2T)),
        ring2Paint,
      );
    }

    final dotPaint = Paint();
    final whiteColor = Colors.white.withAlpha(alpha);
    final mainColor = color.withAlpha(alpha);

    const int count = 16;
    for (int i = 0; i < count; i++) {
      final angle = (i / count) * 2 * math.pi + (i.isEven ? 0.1 : -0.05);
      final speed = i % 3 == 0 ? 125.0 : (i % 2 == 0 ? 92.0 : 68.0);
      final dist = 16 + (speed * eased);
      final gravityY = 24 * progress * progress;
      final pos = Offset(
        center.dx + math.cos(angle) * dist,
        center.dy + math.sin(angle) * dist + gravityY,
      );
      final dotRadius = (i % 2 == 0 ? 4.5 : 3.2) * (1.0 - (progress * 0.65));
      dotPaint.color = i % 3 == 0 ? whiteColor : mainColor;
      canvas.drawCircle(pos, dotRadius, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _ParticleBurstPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

import 'package:flutter/material.dart';

import 'theme.dart';

/// Opening animation for Elder Wand — the app logo reveals with a fade, a gentle
/// scale-up and a breathing purple glow, then fades into [next].
class SplashScreen extends StatefulWidget {
  final Widget next;
  const SplashScreen({super.key, required this.next});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2200))
      ..forward();
    _c.addStatusListener((s) {
      if (s == AnimationStatus.completed && mounted) {
        Navigator.of(context).pushReplacement(PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 550),
          pageBuilder: (_, a, _) =>
              FadeTransition(opacity: a, child: widget.next),
        ));
      }
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  double _seg(double a, double b) => ((_c.value - a) / (b - a)).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Ak.bg0,
      body: DecoratedBox(
        decoration: const BoxDecoration(gradient: Ak.bgGradient),
        child: Center(
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, child) {
              final reveal = Curves.easeOutCubic.transform(_seg(0.0, 0.62));
              final glow = Curves.easeInOut
                      .transform((_c.value * 2).clamp(0.0, 1.0)) *
                  (1 - _seg(0.75, 1.0) * 0.35);
              final scale = 0.86 + 0.14 * reveal;
              return Opacity(
                opacity: reveal,
                child: Transform.scale(
                  scale: scale,
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Ak.purple.withValues(alpha: 0.35 * glow),
                          blurRadius: 70 * glow + 10,
                          spreadRadius: 6 * glow,
                        ),
                      ],
                    ),
                    child: child,
                  ),
                ),
              );
            },
            child: Image.asset(
              'assets/branding/logo.png',
              width: w * 0.66,
              fit: BoxFit.contain,
            ),
          ),
        ),
      ),
    );
  }
}

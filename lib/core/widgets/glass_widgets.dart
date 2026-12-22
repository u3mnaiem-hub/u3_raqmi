import 'dart:ui';

import 'package:flutter/material.dart';

/// Vibrant ambient background gradient that showcases the 2x Glassmorphism
/// blur and drop shadows in both Light Glass (default) and Dark Glass modes.
class GlassScaffoldBackground extends StatelessWidget {
  const GlassScaffoldBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [
                  Color(0xFF040F1A),
                  Color(0xFF0A243B),
                  Color(0xFF0D2E42),
                  Color(0xFF081624),
                ]
              : const [
                  Color(0xFFCDE9F9),
                  Color(0xFFE7F3FC),
                  Color(0xFFD6EBF4),
                  Color(0xFFF3E7D2),
                ],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: -50,
            right: -30,
            child: _AmbientOrb(
              size: 260,
              color: isDark
                  ? const Color(0xFF0EA5E9).withOpacity(0.42)
                  : const Color(0xFF0EA5E9).withOpacity(0.36),
            ),
          ),
          Positioned(
            top: 220,
            left: -70,
            child: _AmbientOrb(
              size: 240,
              color: isDark
                  ? const Color(0xFF14B8A6).withOpacity(0.30)
                  : const Color(0xFF2563EB).withOpacity(0.22),
            ),
          ),
          Positioned(
            bottom: -60,
            right: -40,
            child: _AmbientOrb(
              size: 270,
              color: isDark
                  ? const Color(0xFFD99B26).withOpacity(0.30)
                  : const Color(0xFFD99B26).withOpacity(0.34),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _AmbientOrb extends StatelessWidget {
  const _AmbientOrb({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, color.withOpacity(0.0)],
          ),
        ),
      ),
    );
  }
}

/// 2x Enhanced Glassmorphic container with deep `BackdropFilter` blur (sigma 32),
/// luminous specular glass gradient, crisp reflective rim, and prominent dual drop shadow.
class GlassContainer extends StatelessWidget {
  const GlassContainer({
    super.key,
    required this.child,
    this.borderRadius = 20,
    this.padding,
    this.margin,
    this.blur = 32,
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double blur;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withOpacity(0.45)
                : const Color(0xFF0A2240).withOpacity(0.18),
            blurRadius: 24,
            spreadRadius: 1,
            offset: const Offset(0, 10),
          ),
          BoxShadow(
            color: isDark
                ? const Color(0xFF0EA5E9).withOpacity(0.12)
                : Colors.white.withOpacity(0.75),
            blurRadius: 8,
            offset: const Offset(0, -1),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(borderRadius),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? [
                        Colors.white.withOpacity(0.18),
                        Colors.white.withOpacity(0.07),
                      ]
                    : [
                        Colors.white.withOpacity(0.72),
                        Colors.white.withOpacity(0.36),
                      ],
              ),
              border: Border.all(
                color: isDark
                    ? Colors.white.withOpacity(0.30)
                    : Colors.white.withOpacity(0.95),
                width: 1.4,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Compact frosted glass pill button with 2x blur & crisp drop shadow.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.onTap,
    required this.child,
    this.tooltip,
  });

  final VoidCallback onTap;
  final Widget child;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final btn = Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withOpacity(0.38)
                : const Color(0xFF0A2240).withOpacity(0.16),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? [
                          Colors.white.withOpacity(0.22),
                          Colors.white.withOpacity(0.10),
                        ]
                      : [
                          Colors.white.withOpacity(0.85),
                          Colors.white.withOpacity(0.50),
                        ],
                ),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withOpacity(0.34)
                      : Colors.white.withOpacity(0.95),
                  width: 1.2,
                ),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
    return tooltip != null ? Tooltip(message: tooltip!, child: btn) : btn;
  }
}

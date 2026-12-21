import 'dart:ui';

import 'package:flutter/material.dart';

/// Ambient background gradient that makes true `BackdropFilter` Glassmorphism
/// pop cleanly in both Dark Glass and Light Glass themes.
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
                  Color(0xFF07131E),
                  Color(0xFF0C2538),
                  Color(0xFF091B29),
                  Color(0xFF121C24),
                ]
              : const [
                  Color(0xFFE3F2FA),
                  Color(0xFFF3F8FC),
                  Color(0xFFEAF3F7),
                  Color(0xFFF6F1E7),
                ],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Subtle ambient glow orbs behind the frosted glass panels
          Positioned(
            top: -60,
            right: -40,
            child: _AmbientOrb(
              size: 220,
              color: isDark
                  ? const Color(0xFF0EA5E9).withOpacity(0.26)
                  : const Color(0xFF38BDF8).withOpacity(0.28),
            ),
          ),
          Positioned(
            bottom: -70,
            left: -50,
            child: _AmbientOrb(
              size: 240,
              color: isDark
                  ? const Color(0xFFD99B26).withOpacity(0.18)
                  : const Color(0xFFD99B26).withOpacity(0.22),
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

/// Real frosted glass container using `BackdropFilter(ImageFilter.blur)`.
class GlassContainer extends StatelessWidget {
  const GlassContainer({
    super.key,
    required this.child,
    this.borderRadius = 20,
    this.padding,
    this.margin,
    this.blur = 16,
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
                ? Colors.black.withOpacity(0.24)
                : const Color(0xFF0F4C5C).withOpacity(0.08),
            blurRadius: 18,
            offset: const Offset(0, 6),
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
              color: isDark
                  ? Colors.white.withOpacity(0.09)
                  : Colors.white.withOpacity(0.62),
              border: Border.all(
                color: isDark
                    ? Colors.white.withOpacity(0.18)
                    : Colors.white.withOpacity(0.88),
                width: 1.1,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Compact frosted glass pill button for Language (`ع`/`EN`), Theme (`☀️`/`🌙`), etc.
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
    final btn = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: isDark
                  ? Colors.white.withOpacity(0.13)
                  : Colors.white.withOpacity(0.76),
              border: Border.all(
                color: isDark
                    ? Colors.white.withOpacity(0.24)
                    : const Color(0xFF0F4C5C).withOpacity(0.18),
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
    return tooltip != null ? Tooltip(message: tooltip!, child: btn) : btn;
  }
}

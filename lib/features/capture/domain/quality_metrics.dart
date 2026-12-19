enum QualityIssue { none, blur, glare, shadow, tilt }

class FrameQualityMetrics {
  const FrameQualityMetrics({
    required this.sharpnessScore,
    required this.glareFraction,
    required this.shadowContrastScore,
    required this.tiltDegrees,
  });

  /// Higher is sharper (Laplacian variance proxy, normalized 0..1).
  final double sharpnessScore;

  /// Fraction of blown-out pixels (0..1).
  final double glareFraction;

  /// Illumination unevenness (0 = even, 1 = severe shadow).
  final double shadowContrastScore;

  /// Estimated page tilt relative to camera plane.
  final double tiltDegrees;

  List<QualityIssue> get issues {
    final found = <QualityIssue>[];
    if (sharpnessScore < 0.35) found.add(QualityIssue.blur);
    if (glareFraction > 0.08) found.add(QualityIssue.glare);
    if (shadowContrastScore > 0.45) found.add(QualityIssue.shadow);
    if (tiltDegrees.abs() > 8.0) found.add(QualityIssue.tilt);
    return found;
  }

  bool get isAcceptable => issues.isEmpty;

  double get overallScore {
    final s = sharpnessScore.clamp(0.0, 1.0);
    final g = (1.0 - glareFraction * 5).clamp(0.0, 1.0);
    final sh = (1.0 - shadowContrastScore).clamp(0.0, 1.0);
    final t = (1.0 - (tiltDegrees.abs() / 20.0)).clamp(0.0, 1.0);
    return (0.40 * s + 0.20 * g + 0.20 * sh + 0.20 * t).clamp(0.0, 1.0);
  }
}

/// Normalized bounding box relative to the enhanced, corrected image.
/// All coordinates are in [0.0, 1.0]:
///   left   = x_min
///   top    = y_min
///   right  = x_max
///   bottom = y_max
class NormalizedBox {
  const NormalizedBox({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => (right - left).clamp(0.0, 1.0);
  double get height => (bottom - top).clamp(0.0, 1.0);
  double get centerX => (left + right) / 2.0;
  double get centerY => (top + bottom) / 2.0;

  bool get isValid =>
      left >= 0.0 &&
      top >= 0.0 &&
      right <= 1.0 &&
      bottom <= 1.0 &&
      right > left &&
      bottom > top;

  /// Converts Gemini's native `[y_min, x_min, y_max, x_max]` on a 0..1000 scale
  /// into the app's internal normalized `(left, top, right, bottom)` format.
  factory NormalizedBox.fromGeminiBox2d(List<num> box2d) {
    if (box2d.length != 4) {
      throw ArgumentError.value(
        box2d,
        'box2d',
        'Gemini box_2d must have exactly 4 elements: [y_min, x_min, y_max, x_max]',
      );
    }
    final yMin = box2d[0].toDouble() / 1000.0;
    final xMin = box2d[1].toDouble() / 1000.0;
    final yMax = box2d[2].toDouble() / 1000.0;
    final xMax = box2d[3].toDouble() / 1000.0;

    return NormalizedBox(
      left: xMin.clamp(0.0, 1.0),
      top: yMin.clamp(0.0, 1.0),
      right: xMax.clamp(0.0, 1.0),
      bottom: yMax.clamp(0.0, 1.0),
    );
  }

  /// Strict non-clamping conversion used by post-validation to detect out-of-page boxes.
  factory NormalizedBox.fromGeminiBox2dRaw(List<num> box2d) {
    if (box2d.length != 4) {
      throw ArgumentError('Gemini box_2d must have exactly 4 elements.');
    }
    return NormalizedBox(
      left: box2d[1].toDouble() / 1000.0,
      top: box2d[0].toDouble() / 1000.0,
      right: box2d[3].toDouble() / 1000.0,
      bottom: box2d[2].toDouble() / 1000.0,
    );
  }

  /// Intersection-over-Union (IoU) for aligning words across OCR passes/engines.
  double iou(NormalizedBox other) {
    final ixLeft = left > other.left ? left : other.left;
    final iyTop = top > other.top ? top : other.top;
    final ixRight = right < other.right ? right : other.right;
    final iyBottom = bottom < other.bottom ? bottom : other.bottom;

    if (ixRight <= ixLeft || iyBottom <= iyTop) return 0.0;

    final interArea = (ixRight - ixLeft) * (iyBottom - iyTop);
    final unionArea = (width * height) + (other.width * other.height) - interArea;
    return unionArea <= 0.0 ? 0.0 : interArea / unionArea;
  }

  /// Maps a box inside a horizontal tile `[tileTopFraction, tileBottomFraction]`
  /// back to full-page normalized coordinates.
  NormalizedBox mapFromTile({
    required double tileTopFraction,
    required double tileBottomFraction,
  }) {
    final span = tileBottomFraction - tileTopFraction;
    return NormalizedBox(
      left: left,
      top: (tileTopFraction + top * span).clamp(0.0, 1.0),
      right: right,
      bottom: (tileTopFraction + bottom * span).clamp(0.0, 1.0),
    );
  }

  List<double> toList() => [left, top, right, bottom];

  factory NormalizedBox.fromJson(Map<String, dynamic> json) {
    if (json.containsKey('box_2d') && json['box_2d'] is List) {
      return NormalizedBox.fromGeminiBox2d(
        (json['box_2d'] as List).cast<num>(),
      );
    }
    return NormalizedBox(
      left: (json['left'] as num?)?.toDouble() ?? 0.0,
      top: (json['top'] as num?)?.toDouble() ?? 0.0,
      right: (json['right'] as num?)?.toDouble() ?? 1.0,
      bottom: (json['bottom'] as num?)?.toDouble() ?? 1.0,
    );
  }

  Map<String, dynamic> toJson() => {
        'left': left,
        'top': top,
        'right': right,
        'bottom': bottom,
      };
}

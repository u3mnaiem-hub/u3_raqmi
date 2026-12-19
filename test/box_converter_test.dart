import 'package:flutter_test/flutter_test.dart';
import 'package:u3_raqmi/core/utils/box_converter.dart';

void main() {
  group('NormalizedBox.fromGeminiBox2d', () {
    test('converts [y_min, x_min, y_max, x_max] 0..1000 correctly', () {
      // Gemini format: top=100, left=200, bottom=500, right=850
      final box = NormalizedBox.fromGeminiBox2d([100, 200, 500, 850]);

      expect(box.top, closeTo(0.10, 1e-6));
      expect(box.left, closeTo(0.20, 1e-6));
      expect(box.bottom, closeTo(0.50, 1e-6));
      expect(box.right, closeTo(0.85, 1e-6));
      expect(box.width, closeTo(0.65, 1e-6));
      expect(box.height, closeTo(0.40, 1e-6));
      expect(box.isValid, isTrue);
    });

    test('raw conversion preserves out-of-page coordinates for validation', () {
      final raw = NormalizedBox.fromGeminiBox2dRaw([-20, 0, 1050, 900]);
      expect(raw.top, lessThan(0.0));
      expect(raw.bottom, greaterThan(1.0));
      expect(raw.isValid, isFalse);
    });

    test('computes IoU between overlapping boxes', () {
      const a = NormalizedBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.5);
      const b = NormalizedBox(left: 0.3, top: 0.1, right: 0.7, bottom: 0.5);
      // intersection area = 0.2 * 0.4 = 0.08, union = 0.16 + 0.16 - 0.08 = 0.24
      expect(a.iou(b), closeTo(1 / 3, 1e-6));
    });

    test('maps horizontal tile coordinates back to full-page coordinates', () {
      const tileBox = NormalizedBox(left: 0.1, top: 0.5, right: 0.9, bottom: 1.0);
      final mapped = tileBox.mapFromTile(
        tileTopFraction: 0.25,
        tileBottomFraction: 0.75,
      );
      expect(mapped.top, closeTo(0.50, 1e-6));
      expect(mapped.bottom, closeTo(0.75, 1e-6));
      expect(mapped.left, closeTo(0.10, 1e-6));
      expect(mapped.right, closeTo(0.90, 1e-6));
    });

    test('throws on malformed box_2d length', () {
      expect(() => NormalizedBox.fromGeminiBox2d([10, 20, 30]), throwsArgumentError);
    });
  });
}

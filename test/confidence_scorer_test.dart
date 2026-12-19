import 'package:flutter_test/flutter_test.dart';
import 'package:u3_raqmi/core/utils/box_converter.dart';
import 'package:u3_raqmi/features/documents/domain/models/layout_models.dart';
import 'package:u3_raqmi/features/ocr/domain/confidence_scorer.dart';

void main() {
  group('ConfidenceScorer', () {
    final scorer = ConfidenceScorer();

    test('flags [?] unreadable words with zero confidence', () {
      const word = OcrWord(
        text: '[?]',
        box: NormalizedBox(left: 0.1, top: 0.1, right: 0.2, bottom: 0.15),
        confidence: 0.9,
        selfReportedConfidence: 0.9,
      );
      final scored = scorer.scoreWord(word);
      expect(scored.confidence, 0.0);
      expect(scored.flags, contains(WordFlag.uncertain));
    });

    test('penalizes words when Vision disagrees with Gemini', () {
      const base = OcrWord(
        text: 'محمد',
        box: NormalizedBox(left: 0.1, top: 0.1, right: 0.2, bottom: 0.15),
        confidence: 0.95,
        selfReportedConfidence: 0.95,
        regionQualityScore: 0.95,
      );
      final disagreed = base.copyWith(visionDisagreed: true);
      expect(
        scorer.scoreWord(disagreed).confidence,
        lessThan(scorer.scoreWord(base).confidence),
      );
      expect(scorer.scoreWord(disagreed).flags, contains(WordFlag.uncertain));
    });
  });
}

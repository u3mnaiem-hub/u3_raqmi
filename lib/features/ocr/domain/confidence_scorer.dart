import '../../../core/constants/app_constants.dart';
import '../../documents/domain/models/layout_models.dart';

/// Computes trustworthy per-word confidence from multiple independent signals
/// instead of trusting model self-reported probability blindly (Section 4).
class ConfidenceScorer {
  OcrWord scoreWord(OcrWord word) {
    if (word.text.trim() == '[?]') {
      return word.copyWith(
        confidence: 0.0,
        flags: _ensureFlag(word.flags, WordFlag.uncertain),
      );
    }

    double score = 0.45 * word.selfReportedConfidence.clamp(0.0, 1.0) +
        0.25 * word.regionQualityScore.clamp(0.0, 1.0) +
        0.30;

    if (word.pass2Disagreed) {
      score -= 0.22;
    }
    if (word.visionDisagreed) {
      score -= 0.26;
    }

    score = score.clamp(0.0, 1.0);
    final updatedFlags = score < AppConstants.wordConfidenceThreshold
        ? _ensureFlag(word.flags, WordFlag.uncertain)
        : word.flags;

    return word.copyWith(confidence: score, flags: updatedFlags);
  }

  PageLayout scorePage(PageLayout layout, {double regionQualityScore = 1.0}) {
    final scoredBlocks = <OcrBlock>[];
    final allScores = <double>[];

    for (final block in layout.blocks) {
      final scoredLines = block.lines.map((line) {
        final scoredWords = line.words.map((w) {
          final scored = scoreWord(
            w.copyWith(regionQualityScore: regionQualityScore),
          );
          allScores.add(scored.confidence);
          return scored;
        }).toList();
        return line.copyWith(words: scoredWords);
      }).toList();

      scoredBlocks.add(block.copyWith(lines: scoredLines));
    }

    final overall = allScores.isEmpty
        ? 0.0
        : allScores.reduce((a, b) => a + b) / allScores.length;

    return PageLayout(
      widthPx: layout.widthPx,
      heightPx: layout.heightPx,
      physicalWidthMm: layout.physicalWidthMm,
      physicalHeightMm: layout.physicalHeightMm,
      orientationDegrees: layout.orientationDegrees,
      readingDirection: layout.readingDirection,
      margins: layout.margins,
      columnsCount: layout.columnsCount,
      hasRuledLines: layout.hasRuledLines,
      hasGrid: layout.hasGrid,
      blocks: scoredBlocks,
      overallConfidence: overall,
      engineUsed: layout.engineUsed,
    );
  }

  List<WordFlag> _ensureFlag(List<WordFlag> flags, WordFlag target) {
    if (flags.contains(target)) return flags;
    return [...flags, target];
  }
}

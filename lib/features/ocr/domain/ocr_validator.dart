import '../../documents/domain/models/layout_models.dart';

class ValidationResult {
  const ValidationResult({required this.isValid, this.issues = const []});

  final bool isValid;
  final List<String> issues;
}

/// Post-validation checks (Section 5) before accepting an OCR response.
class OcrValidator {
  ValidationResult validate(
    PageLayout layout, {
    int? cloudVisionLineCount,
    String? cloudVisionFullText,
  }) {
    final issues = <String>[];

    if (layout.blocks.isEmpty) {
      issues.add('OCR returned zero blocks.');
    }

    for (final block in layout.blocks) {
      if (!block.box.isValid) {
        issues.add('Invalid block bounding box on block ${block.id}.');
      }
      for (final line in block.lines) {
        if (!line.box.isValid) {
          issues.add('Invalid line bounding box in block ${block.id}.');
        }
      }
    }

    // Reading order sanity check (major vertical inversions within single column).
    if (layout.columnsCount == 1 && layout.blocks.length >= 2) {
      int inversions = 0;
      for (var i = 1; i < layout.blocks.length; i++) {
        final prev = layout.blocks[i - 1];
        final curr = layout.blocks[i];
        if (!prev.isVisualRegion &&
            !curr.isVisualRegion &&
            prev.type != BlockType.marginNote &&
            curr.type != BlockType.marginNote) {
          if (curr.box.top + 0.18 < prev.box.top) {
            inversions++;
          }
        }
      }
      if (inversions > (layout.blocks.length / 2).ceil()) {
        issues.add('Reading order severely contradicts vertical block positions.');
      }
    }

    // Cross-check line count divergence against Cloud Vision when available.
    if (cloudVisionLineCount != null && cloudVisionLineCount >= 4) {
      final geminiLineCount =
          layout.blocks.fold<int>(0, (sum, b) => sum + b.lines.length);
      final ratio = geminiLineCount / cloudVisionLineCount;
      if (ratio < 0.35 || ratio > 2.8) {
        issues.add(
          'Line count diverges sharply from Cloud Vision (gemini=$geminiLineCount, vision=$cloudVisionLineCount).',
        );
      }
    }

    // Lightweight hallucination check against Cloud Vision tokens when provided.
    if (cloudVisionFullText != null && cloudVisionFullText.trim().length > 20) {
      final visionTokens = _tokenize(cloudVisionFullText);
      final geminiWords = layout.allWords
          .map((w) => w.text)
          .where((t) => t != '[?]' && t.length >= 3)
          .toList();
      if (geminiWords.length >= 8 && visionTokens.isNotEmpty) {
        final overlapCount =
            geminiWords.where((w) => visionTokens.contains(_normalize(w))).length;
        final overlapRatio = overlapCount / geminiWords.length;
        if (overlapRatio < 0.25) {
          issues.add(
            'Low lexical overlap with Cloud Vision (${(overlapRatio * 100).round()}%); possible hallucination.',
          );
        }
      }
    }

    return ValidationResult(isValid: issues.isEmpty, issues: issues);
  }

  Set<String> _tokenize(String text) => text
      .split(RegExp(r'\s+'))
      .map(_normalize)
      .where((t) => t.length >= 2)
      .toSet();

  String _normalize(String s) => s
      .replaceAll(RegExp(r'[\u064B-\u0652\u0640]'), '')
      .replaceAll(RegExp(r'[^\w\u0600-\u06FF]'), '')
      .toLowerCase();
}

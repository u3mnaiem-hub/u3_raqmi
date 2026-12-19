import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_tesseract_ocr/flutter_tesseract_ocr.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/utils/bidi_utils.dart';
import '../../../core/utils/box_converter.dart';
import '../../documents/domain/models/layout_models.dart';
import '../../preprocessing/data/image_preprocessor.dart';
import '../domain/ocr_engine.dart';

/// Built-in 100% free, zero-key, offline Arabic + English OCR engine powered by
/// bundled Tesseract traineddata (`ara.traineddata` + `eng.traineddata`).
/// Works immediately on any Android phone with NO API key and NO Firebase!
/// We intentionally do NOT use Google ML Kit because it does not support Arabic.
class TesseractOfflineEngine implements OcrEngine {
  TesseractOfflineEngine({ImagePreprocessor? preprocessor})
      : _preprocessor = preprocessor ?? ImagePreprocessor();

  final ImagePreprocessor _preprocessor;

  @override
  String get engineId => 'tesseract_offline';

  @override
  bool get isOfflineFallback => true;

  @override
  Future<OcrEngineResult> runPass1({
    required Uint8List imageBytes,
    required OcrRequestContext context,
  }) async {
    final prepared = await _preprocessor.prepareForTesseractFallback(imageBytes);
    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
      '${tempDir.path}/tess_input_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    await tempFile.writeAsBytes(prepared, flush: true);

    final langs = _resolveTesseractLangs(context.expectedLanguages);

    try {
      var rawText = await FlutterTesseractOcr.extractText(
        tempFile.path,
        language: langs,
        args: {
          'preserve_interword_spaces': '1',
          'psm': '6', // Uniform block of text — dramatically better for Arabic RTL
          'oem': '1', // LSTM neural net engine only
        },
      );

      // Fallback to PSM 4 (single column variable sizes) if PSM 6 returned almost nothing
      if (rawText.trim().length < 5) {
        rawText = await FlutterTesseractOcr.extractText(
          tempFile.path,
          language: langs,
          args: {
            'preserve_interword_spaces': '1',
            'psm': '4',
            'oem': '1',
          },
        );
      }

      final paragraphs = _splitParagraphs(rawText, context.preserveLineBreaks);
      final blocks = <OcrBlock>[];
      final totalBlocks = paragraphs.isEmpty ? 1 : paragraphs.length;

      for (var bi = 0; bi < paragraphs.length; bi++) {
        final pLines = paragraphs[bi];
        final blockTop = (0.04 + (bi / totalBlocks) * 0.90).clamp(0.0, 0.98);
        final blockBottom =
            (0.04 + ((bi + 1) / totalBlocks) * 0.90).clamp(blockTop + 0.01, 0.99);
        final blockDir = BidiUtils.inferDirection(pLines.join(' '));
        final lineCount = pLines.isEmpty ? 1 : pLines.length;

        final ocrLines = <OcrLine>[];
        for (var li = 0; li < pLines.length; li++) {
          final lineText = pLines[li];
          final lTop = blockTop + (li / lineCount) * (blockBottom - blockTop);
          final lBot =
              blockTop + ((li + 1) / lineCount) * (blockBottom - blockTop);
          final lineDir = BidiUtils.inferDirection(lineText, fallback: blockDir);
          final tokens = lineText
              .split(RegExp(r'\s+'))
              .where((w) => w.isNotEmpty)
              .toList();
          final tokenCount = tokens.isEmpty ? 1 : tokens.length;

          final words = <OcrWord>[];
          for (var wi = 0; wi < tokens.length; wi++) {
            // RTL words progress right-to-left across the line
            final fracStart = wi / tokenCount;
            final fracEnd = (wi + 1) / tokenCount;
            final left = lineDir == 'rtl'
                ? (0.94 - fracEnd * 0.88).clamp(0.04, 0.96)
                : (0.06 + fracStart * 0.88).clamp(0.04, 0.96);
            final right = lineDir == 'rtl'
                ? (0.94 - fracStart * 0.88).clamp(left + 0.01, 0.98)
                : (0.06 + fracEnd * 0.88).clamp(left + 0.01, 0.98);

            words.add(
              OcrWord(
                text: tokens[wi],
                box: NormalizedBox(
                  left: left,
                  top: lTop,
                  right: right,
                  bottom: lBot,
                ),
                confidence: 0.72,
                selfReportedConfidence: 0.72,
              ),
            );
          }

          ocrLines.add(
            OcrLine(
              text: lineText,
              box: NormalizedBox(
                left: 0.05,
                top: lTop,
                right: 0.95,
                bottom: lBot,
              ),
              direction: lineDir,
              words: words,
            ),
          );
        }

        blocks.add(
          OcrBlock(
            id: 'tess_blk_$bi',
            type: bi == 0 && pLines.length == 1 && pLines.first.length < 60
                ? BlockType.heading
                : BlockType.paragraph,
            box: NormalizedBox(
              left: 0.05,
              top: blockTop,
              right: 0.95,
              bottom: blockBottom,
            ),
            direction: blockDir,
            alignment:
                blockDir == 'rtl' ? TextAlignment.right : TextAlignment.left,
            lines: ocrLines,
          ),
        );
      }

      return OcrEngineResult(
        layout: PageLayout(
          widthPx: 2480,
          heightPx: 3508,
          readingDirection: BidiUtils.inferDirection(rawText),
          blocks: blocks,
          overallConfidence: blocks.isEmpty ? 0.0 : 0.72,
          engineUsed: 'tesseract_offline',
        ),
        engineName: 'tesseract_offline',
        isLowAccuracyOffline: true,
      );
    } finally {
      if (tempFile.existsSync()) {
        await tempFile.delete();
      }
    }
  }

  @override
  Future<OcrEngineResult> runPass2Verify({
    required Uint8List imageBytes,
    required PageLayout pass1Layout,
    required OcrRequestContext context,
  }) async {
    return OcrEngineResult(
      layout: pass1Layout,
      engineName: 'tesseract_offline',
      isLowAccuracyOffline: true,
    );
  }

  String _resolveTesseractLangs(List<String> expected) {
    final hasAr = expected.contains('ar');
    final hasEn = expected.contains('en');
    if (hasAr && hasEn) return 'ara+eng';
    if (hasAr) return 'ara';
    if (hasEn) return 'eng';
    return 'ara+eng';
  }

  List<List<String>> _splitParagraphs(String rawText, bool preserveLineBreaks) {
    final normalized = rawText.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) return const [];

    final rawBlocks = normalized.split(RegExp(r'\n\s*\n+'));
    final result = <List<String>>[];
    for (final blk in rawBlocks) {
      final lines = blk
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      if (lines.isEmpty) continue;
      if (preserveLineBreaks) {
        result.add(lines);
      } else {
        result.add([lines.join(' ')]);
      }
    }
    return result;
  }
}

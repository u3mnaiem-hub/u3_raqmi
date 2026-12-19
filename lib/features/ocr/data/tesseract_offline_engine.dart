import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_tesseract_ocr/flutter_tesseract_ocr.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/utils/bidi_utils.dart';
import '../../../core/utils/box_converter.dart';
import '../../documents/domain/models/layout_models.dart';
import '../../preprocessing/data/image_preprocessor.dart';
import '../domain/ocr_engine.dart';

/// Offline fallback using Tesseract (ara+eng).
/// Clearly labeled LOW ACCURACY. We intentionally do NOT use Google ML Kit
/// on-device text recognition because it does not support Arabic.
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
    // Binarization is strictly used ONLY for this offline Tesseract fallback.
    final binarized = await _preprocessor.prepareForTesseractFallback(imageBytes);
    final tempDir = await getTemporaryDirectory();
    final tempFile = File('${tempDir.path}/tess_input_${DateTime.now().millisecondsSinceEpoch}.png');
    await tempFile.writeAsBytes(binarized, flush: true);

    try {
      final rawText = await FlutterTesseractOcr.extractText(
        tempFile.path,
        language: 'ara+eng',
        args: {'preserve_interword_spaces': '1', 'psm': '6'},
      );

      final lines = rawText
          .split('\n')
          .map((l) => l.trimRight())
          .where((l) => l.isNotEmpty)
          .toList();

      final ocrLines = <OcrLine>[];
      for (var i = 0; i < lines.length; i++) {
        final top = lines.isEmpty ? 0.0 : i / lines.length;
        final bottom = lines.isEmpty ? 1.0 : (i + 1) / lines.length;
        final dir = BidiUtils.inferDirection(lines[i]);
        final words = lines[i]
            .split(RegExp(r'\s+'))
            .where((w) => w.isNotEmpty)
            .map(
              (w) => OcrWord(
                text: w,
                box: NormalizedBox(left: 0.05, top: top, right: 0.95, bottom: bottom),
                confidence: 0.45,
                selfReportedConfidence: 0.45,
                flags: const [WordFlag.uncertain],
              ),
            )
            .toList();
        ocrLines.add(
          OcrLine(
            text: lines[i],
            box: NormalizedBox(left: 0.05, top: top, right: 0.95, bottom: bottom),
            direction: dir,
            words: words,
          ),
        );
      }

      return OcrEngineResult(
        layout: PageLayout(
          widthPx: 2480,
          heightPx: 3508,
          readingDirection: BidiUtils.inferDirection(rawText),
          blocks: [
            OcrBlock(
              id: 'tess_blk_0',
              type: BlockType.paragraph,
              box: const NormalizedBox(left: 0.05, top: 0.05, right: 0.95, bottom: 0.95),
              direction: BidiUtils.inferDirection(rawText),
              lines: ocrLines,
            ),
          ],
          overallConfidence: 0.45,
          engineUsed: 'tesseract_offline',
        ),
        engineName: 'tesseract_offline',
        isLowAccuracyOffline: true,
        warnings: const [
          'Offline Tesseract mode (ara+eng): LOW ACCURACY. Connect to internet for high-accuracy Gemini OCR.',
        ],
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
}

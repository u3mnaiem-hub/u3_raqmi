import 'dart:async';
import 'dart:math' as math;

import '../../../core/constants/app_constants.dart';
import '../../documents/data/database/app_database.dart';
import '../../documents/domain/models/layout_models.dart';
import '../../preprocessing/data/image_preprocessor.dart';
import '../domain/confidence_scorer.dart';
import '../domain/ocr_engine.dart';
import '../domain/ocr_validator.dart';
import 'cloud_vision_engine.dart';

class OcrPipelineProgress {
  const OcrPipelineProgress({
    required this.stageLabel,
    required this.fraction,
    this.isLowAccuracyOffline = false,
  });

  final String stageLabel;
  final double fraction; // 0..1
  final bool isLowAccuracyOffline;
}

class OcrPipelineService {
  OcrPipelineService({
    required this.primaryEngine,
    required this.offlineEngine,
    required this.visionVerifier,
    required this.database,
    ImagePreprocessor? preprocessor,
    OcrValidator? validator,
    ConfidenceScorer? scorer,
  })  : _preprocessor = preprocessor ?? ImagePreprocessor(),
        _validator = validator ?? OcrValidator(),
        _scorer = scorer ?? ConfidenceScorer();

  final OcrEngine primaryEngine;
  final OcrEngine offlineEngine;
  final CloudVisionVerifier visionVerifier;
  final AppDatabase database;
  final ImagePreprocessor _preprocessor;
  final OcrValidator _validator;
  final ConfidenceScorer _scorer;

  Future<PageLayout> processPage({
    required String originalImagePath,
    required String enhancedOutputPath,
    required OcrRequestContext context,
    required bool highAccuracyMode,
    void Function(OcrPipelineProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    void checkCancel() {
      if (isCancelled?.call() == true) {
        throw StateError('OCR cancelled by user.');
      }
    }

    onProgress?.call(const OcrPipelineProgress(stageLabel: 'Preparing image…', fraction: 0.10));
    final prepared = await _preprocessor.prepareForAiOcr(
      originalPath: originalImagePath,
      outputPath: enhancedOutputPath,
    );
    checkCancel();

    // Check hash cache first.
    final engineKey = highAccuracyMode ? 'gemini+vision' : 'gemini';
    final cached = await database.readCachedLayout(prepared.imageHash, engineKey);
    if (cached != null) {
      onProgress?.call(const OcrPipelineProgress(stageLabel: 'Loaded from cache', fraction: 1.0));
      return cached;
    }

    final dictTerms = await database.topDictionaryTerms(limit: 60);
    final enrichedCtx = OcrRequestContext(
      documentType: context.documentType,
      expectedLanguages: context.expectedLanguages,
      personalDictionaryTerms: [
        ...context.personalDictionaryTerms,
        ...dictTerms,
      ],
      preserveLineBreaks: context.preserveLineBreaks,
      handwritingMode: context.handwritingMode,
    );

    try {
      // Pass 1: Transcribe + Layout (with exponential backoff retry)
      onProgress?.call(const OcrPipelineProgress(stageLabel: 'Pass 1: Transcribing…', fraction: 0.30));
      var pass1Result = await _withRetry(
        () => primaryEngine.runPass1(
          imageBytes: prepared.enhancedBytes,
          context: enrichedCtx,
        ),
      );
      checkCancel();

      // Pass 2: Verify uncertain & dot-sensitive words
      onProgress?.call(const OcrPipelineProgress(stageLabel: 'Pass 2: Verifying dots & words…', fraction: 0.60));
      var layout = pass1Result.layout;
      final pass2Result = await _withRetry(
        () => primaryEngine.runPass2Verify(
          imageBytes: prepared.enhancedBytes,
          pass1Layout: layout,
          context: enrichedCtx,
        ),
      );
      layout = pass2Result.layout;
      checkCancel();

      // Pass 3: Optional Cloud Vision cross-check (never discards Gemini if Vision isn't configured)
      CloudVisionResult? visionRes;
      if (highAccuracyMode) {
        try {
          onProgress?.call(const OcrPipelineProgress(stageLabel: 'Pass 3: Cross-checking with Cloud Vision…', fraction: 0.80));
          visionRes = await _withRetry(() => visionVerifier.verify(prepared.enhancedBytes));
          layout = visionVerifier.crossCheck(layout, visionRes);
          checkCancel();
        } catch (_) {
          // Keep Gemini Pass 1+2 result if Cloud Vision backend/key is unavailable.
        }
      }

      // Post-validation (retry once if invalid)
      final validation = _validator.validate(
        layout,
        cloudVisionLineCount: visionRes?.lineCount,
        cloudVisionFullText: visionRes?.fullText,
      );
      if (!validation.isValid) {
        onProgress?.call(const OcrPipelineProgress(stageLabel: 'Re-validating layout…', fraction: 0.88));
        final retryPass1 = await primaryEngine.runPass1(
          imageBytes: prepared.enhancedBytes,
          context: enrichedCtx,
        );
        layout = retryPass1.layout;
      }

      final scored = _scorer.scorePage(
        layout,
        regionQualityScore: prepared.regionQualityScore,
      );
      await database.writeCachedLayout(
        imageHash: prepared.imageHash,
        engine: engineKey,
        layout: scored,
      );
      onProgress?.call(const OcrPipelineProgress(stageLabel: 'Done', fraction: 1.0));
      return scored;
    } catch (_) {
      // Offline fallback: Tesseract (ara+eng), clearly labeled low accuracy
      onProgress?.call(
        const OcrPipelineProgress(
          stageLabel: 'Offline Tesseract fallback (low accuracy)…',
          fraction: 0.85,
          isLowAccuracyOffline: true,
        ),
      );
      final fallback = await offlineEngine.runPass1(
        imageBytes: prepared.enhancedBytes,
        context: enrichedCtx,
      );
      return fallback.layout;
    }
  }

  Future<T> _withRetry<T>(Future<T> Function() action) async {
    Object? lastError;
    for (var attempt = 0; attempt < AppConstants.maxOcrRetries; attempt++) {
      try {
        return await action();
      } catch (e) {
        lastError = e;
        final delayMs = (math.pow(2, attempt) * 600).round();
        await Future<void>.delayed(Duration(milliseconds: delayMs));
      }
    }
    throw lastError ?? StateError('OCR operation failed after retries.');
  }
}

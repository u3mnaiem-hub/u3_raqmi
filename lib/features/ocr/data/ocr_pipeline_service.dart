import 'dart:async';
import 'dart:math' as math;

import '../../../core/constants/app_constants.dart';
import '../../../core/errors/failures.dart';
import '../../../core/utils/box_converter.dart';
import '../../documents/data/database/app_database.dart';
import '../../documents/domain/models/layout_models.dart';
import '../../preprocessing/data/image_preprocessor.dart';
import '../domain/confidence_scorer.dart';
import '../domain/ocr_engine.dart';
import '../domain/ocr_validator.dart';
import 'cloud_vision_engine.dart';
import 'gemini_ocr_engine.dart';

class OcrPipelineProgress {
  const OcrPipelineProgress({
    required this.stageLabel,
    required this.fraction,
  });

  final String stageLabel;
  final double fraction; // 0..1
}

/// Gemini-only online OCR pipeline (local offline OCR completely removed).
class OcrPipelineService {
  OcrPipelineService({
    required this.primaryEngine,
    required this.visionVerifier,
    required this.database,
    ImagePreprocessor? preprocessor,
    OcrValidator? validator,
    ConfidenceScorer? scorer,
  })  : _preprocessor = preprocessor ?? ImagePreprocessor(),
        _validator = validator ?? OcrValidator(),
        _scorer = scorer ?? ConfidenceScorer();

  final OcrEngine primaryEngine;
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
    bool fastMode = false,
    void Function(OcrPipelineProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    void checkCancel() {
      if (isCancelled?.call() == true) {
        throw StateError('تم إلغاء التحويل.');
      }
    }

    if (primaryEngine is GeminiOcrEngine &&
        !await (primaryEngine as GeminiOcrEngine).isConfigured()) {
      throw const AppFailure(
        'مفتاح Gemini API غير مفعّل — يرجى إضافته من الإعدادات أولاً.',
        code: 'gemini_not_configured',
      );
    }

    onProgress?.call(
      const OcrPipelineProgress(
        stageLabel: 'جاري تجهيز الصورة…',
        fraction: 0.15,
      ),
    );
    final prepared = await _preprocessor.prepareForAiOcr(
      originalPath: originalImagePath,
      outputPath: enhancedOutputPath,
    );
    checkCancel();

    final langKey = context.expectedLanguages.join('+');
    final modeTag = context.allowHeadingRewrite ? 'rw' : 'vb';
    final engineKey = highAccuracyMode
        ? 'gemini+vision:$langKey:$modeTag'
        : 'gemini_rich:$langKey:$modeTag';

    final cached = await database.readCachedLayout(prepared.imageHash, engineKey);
    if (cached != null) {
      onProgress?.call(
        const OcrPipelineProgress(
          stageLabel: 'تم التحميل من الذاكرة',
          fraction: 1.0,
        ),
      );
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
      allowHeadingRewrite: context.allowHeadingRewrite,
    );

    try {
      // Pass 1: Transcribe + Rich Formatting via Gemini
      onProgress?.call(
        const OcrPipelineProgress(
          stageLabel: 'جاري تحويل الصفحة في وضع الأونلاين…',
          fraction: 0.35,
        ),
      );
      final pass1Result = await _withRetry(
        () => primaryEngine.runPass1(
          imageBytes: prepared.enhancedBytes,
          context: enrichedCtx,
        ),
        onWaiting: (seconds, isRateLimit) {
          onProgress?.call(
            OcrPipelineProgress(
              stageLabel: isRateLimit
                  ? 'انتظار حد طلبات Gemini ($seconds ثانية) ثم الاستكمال تلقائياً…'
                  : 'إعادة المحاولة بعد $seconds ثوانٍ…',
              fraction: 0.40,
            ),
          );
        },
      );
      checkCancel();

      // Pass 2: Only run when NOT in Fast Mode and truly uncertain words exist
      var layout = pass1Result.layout;
      final needsPass2 = !fastMode &&
          (layout.uncertainWords.length >= 2 ||
              layout.uncertainWords.any((w) => w.text.trim() == '[?]'));
      if (needsPass2) {
        try {
          onProgress?.call(
            const OcrPipelineProgress(
              stageLabel: 'جاري تدقيق النقاط والكلمات…',
              fraction: 0.70,
            ),
          );
          final pass2Result = await _withRetry(
            () => primaryEngine.runPass2Verify(
              imageBytes: prepared.enhancedBytes,
              pass1Layout: layout,
              context: enrichedCtx,
            ),
          );
          if (pass2Result.layout.blocks.isNotEmpty) {
            layout = pass2Result.layout;
          }
          checkCancel();
        } catch (_) {
          // Keep verified Pass 1 result.
        }
      }

      // Pass 3: Optional Cloud Vision cross-check
      CloudVisionResult? visionRes;
      if (highAccuracyMode && !fastMode) {
        try {
          onProgress?.call(
            const OcrPipelineProgress(
              stageLabel: 'جاري المقارنة الإضافية…',
              fraction: 0.85,
            ),
          );
          final v = await _withRetry(
            () => visionVerifier.verify(prepared.enhancedBytes),
          );
          visionRes = v;
          layout = visionVerifier.crossCheck(layout, v);
          checkCancel();
        } catch (_) {}
      }

      final validation = _validator.validate(
        layout,
        cloudVisionLineCount: visionRes?.lineCount,
        cloudVisionFullText: visionRes?.fullText,
      );
      if (!validation.isValid) {
        try {
          final retryPass1 = await primaryEngine.runPass1(
            imageBytes: prepared.enhancedBytes,
            context: enrichedCtx,
          );
          if (retryPass1.layout.blocks.isNotEmpty) {
            layout = retryPass1.layout;
          }
        } catch (_) {}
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
      onProgress?.call(
        const OcrPipelineProgress(stageLabel: 'تم بنجاح', fraction: 1.0),
      );
      return scored;
    } catch (e) {
      onProgress?.call(
        OcrPipelineProgress(
          stageLabel: 'تعذر الاتصال بـ Gemini في هذه الصفحة: $e',
          fraction: 1.0,
        ),
      );
      return PageLayout(
        widthPx: prepared.widthPx,
        heightPx: prepared.heightPx,
        readingDirection: 'rtl',
        blocks: [
          OcrBlock(
            id: 'failed_blk_0',
            type: BlockType.paragraph,
            box: const NormalizedBox(left: 0.05, top: 0.05, right: 0.95, bottom: 0.25),
            direction: 'rtl',
            lines: [
              OcrLine(
                text:
                    '⚠️ تعذر الاتصال بـ Gemini في هذه الصفحة ($e).\nاضغط «إعادة المحاولة» بعد التأكد من الإنترنت ومفتاح Gemini.',
                box: const NormalizedBox(left: 0.05, top: 0.05, right: 0.95, bottom: 0.25),
                direction: 'rtl',
              ),
            ],
          ),
        ],
        overallConfidence: 0.0,
        engineUsed: 'gemini_failed',
      );
    }
  }

  Future<T> _withRetry<T>(
    Future<T> Function() action, {
    void Function(int waitSeconds, bool isRateLimit)? onWaiting,
  }) async {
    Object? lastError;
    for (var attempt = 0; attempt < AppConstants.maxOcrRetries; attempt++) {
      try {
        return await action();
      } catch (e) {
        lastError = e;
        if (attempt >= AppConstants.maxOcrRetries - 1) break;

        final errText = e.toString();
        final isRateLimit = errText.contains('429') ||
            errText.contains('RESOURCE_EXHAUSTED') ||
            errText.contains('503');

        final int delaySec = isRateLimit
            ? (attempt == 0 ? 6 : (attempt == 1 ? 14 : 24))
            : (math.pow(2, attempt).round() * 2);

        onWaiting?.call(delaySec, isRateLimit);
        await Future<void>.delayed(Duration(seconds: delaySec));
      }
    }
    throw lastError ?? StateError('OCR operation failed after retries.');
  }
}

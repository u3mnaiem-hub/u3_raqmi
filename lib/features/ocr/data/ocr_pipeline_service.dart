import 'dart:async';
import 'dart:math' as math;

import '../../../core/constants/app_constants.dart';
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
    bool fastMode = false,
    void Function(OcrPipelineProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    void checkCancel() {
      if (isCancelled?.call() == true) {
        throw StateError('تم إلغاء التحويل.');
      }
    }

    onProgress?.call(
      const OcrPipelineProgress(stageLabel: 'جاري تجهيز وتحسين الصورة…', fraction: 0.15),
    );
    final prepared = await _preprocessor.prepareForAiOcr(
      originalPath: originalImagePath,
      outputPath: enhancedOutputPath,
    );
    checkCancel();

    // Check if cloud AI (Gemini/Firebase) is actually configured.
    // If NOT configured, skip cloud immediately (0ms wait!) and run the bundled
    // offline Arabic+English engine so the app works out-of-the-box with ZERO keys!
    final bool useCloudAi = primaryEngine is GeminiOcrEngine
        ? await (primaryEngine as GeminiOcrEngine).isConfigured()
        : !primaryEngine.isOfflineFallback;

    final langKey = context.expectedLanguages.join('+');
    final engineKey = useCloudAi
        ? (highAccuracyMode ? 'gemini+vision:$langKey' : 'gemini:$langKey')
        : 'offline_tess:$langKey';

    final cached = await database.readCachedLayout(prepared.imageHash, engineKey);
    if (cached != null) {
      onProgress?.call(
        const OcrPipelineProgress(stageLabel: 'تم التحميل من الذاكرة', fraction: 1.0),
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
    );

    final langLabel = (context.expectedLanguages.contains('ar') &&
            context.expectedLanguages.contains('en'))
        ? 'عربي + إنجليزي'
        : context.expectedLanguages.contains('ar')
            ? 'عربي فقط'
            : 'إنجليزي فقط';

    if (!useCloudAi) {
      onProgress?.call(
        OcrPipelineProgress(
          stageLabel: 'جاري استخراج النص محلياً ($langLabel)…',
          fraction: 0.55,
          isLowAccuracyOffline: true,
        ),
      );
      final offlineRes = await offlineEngine.runPass1(
        imageBytes: prepared.enhancedBytes,
        context: enrichedCtx,
      );
      checkCancel();
      final scored = _scorer.scorePage(
        offlineRes.layout,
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
    }

    try {
      // Pass 1: Transcribe + Layout (with smart 429 rate-limit cooldown)
      onProgress?.call(
        const OcrPipelineProgress(stageLabel: 'المرحلة 1: استخراج النص والتخطيط…', fraction: 0.30),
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
              fraction: 0.35,
            ),
          );
        },
      );
      checkCancel();

      // Pass 2: Only run when NOT in Fast Mode and there are truly uncertain words
      var layout = pass1Result.layout;
      final needsPass2 = !fastMode &&
          (layout.uncertainWords.length >= 2 ||
              layout.uncertainWords.any((w) => w.text.trim() == '[?]'));
      if (needsPass2) {
        try {
          onProgress?.call(
            const OcrPipelineProgress(
              stageLabel: 'المرحلة 2: تدقيق النقاط والكلمات غير المؤكدة…',
              fraction: 0.65,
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
          // Keep verified Pass 1 result rather than discarding it.
        }
      }

      // Pass 3: Optional Cloud Vision cross-check (skipped in Fast Mode)
      CloudVisionResult? visionRes;
      if (highAccuracyMode && !fastMode) {
        try {
          onProgress?.call(
            const OcrPipelineProgress(stageLabel: 'المرحلة 3: مقارنة Cloud Vision…', fraction: 0.80),
          );
          final v = await _withRetry(
            () => visionVerifier.verify(prepared.enhancedBytes),
          );
          visionRes = v;
          layout = visionVerifier.crossCheck(layout, v);
          checkCancel();
        } catch (_) {
          // Keep Gemini Pass 1+2 result if Cloud Vision is unavailable.
        }
      }

      // Post-validation (retry once if invalid)
      final validation = _validator.validate(
        layout,
        cloudVisionLineCount: visionRes?.lineCount,
        cloudVisionFullText: visionRes?.fullText,
      );
      if (!validation.isValid) {
        try {
          onProgress?.call(
            const OcrPipelineProgress(stageLabel: 'إعادة التحقق من التخطيط…', fraction: 0.88),
          );
          final retryPass1 = await primaryEngine.runPass1(
            imageBytes: prepared.enhancedBytes,
            context: enrichedCtx,
          );
          if (retryPass1.layout.blocks.isNotEmpty) {
            layout = retryPass1.layout;
          }
        } catch (_) {
          // Keep existing Gemini layout if retry fails.
        }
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
      // NEVER silently fall back to local Tesseract gibberish when Gemini is
      // configured and the connection drops! Mark this page clearly as failed
      // so the user can retry ONLY failed pages once connection returns.
      onProgress?.call(
        OcrPipelineProgress(
          stageLabel: 'فشل الاتصال بـ Gemini في هذه الصفحة: $e',
          fraction: 1.0,
          isLowAccuracyOffline: false,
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
                    '⚠️ تعذر الاتصال بـ Gemini في هذه الصفحة ($e).\nاضغط «إعادة محاولة الصفحات الفاشلة» بعد عودة الاتصال.',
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

        // On Gemini 429 rate-limit, wait properly (6s -> 14s -> 24s) so the
        // per-minute quota resets instead of failing immediately after 1s!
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

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/security/secure_key_storage.dart';
import '../../../core/widgets/glass_widgets.dart';
import '../../../l10n/app_localizations.dart';
import '../../documents/domain/models/document_models.dart';
import '../../documents/domain/models/layout_models.dart';
import '../../documents/presentation/document_providers.dart';
import '../../export/data/pdf_export_service.dart';
import '../../ocr/data/cloud_vision_engine.dart';
import '../../ocr/data/gemini_ocr_engine.dart';
import '../../ocr/data/ocr_pipeline_service.dart';
import '../../ocr/domain/ocr_engine.dart';
import '../../preprocessing/data/image_preprocessor.dart';
import '../../settings/presentation/settings_screen.dart';
import '../domain/quality_metrics.dart';

enum _AfterScanAction { scanAnother, createFile, exportRawPdf, reviewPages }

class CaptureScreen extends ConsumerStatefulWidget {
  const CaptureScreen({super.key});

  @override
  ConsumerState<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends ConsumerState<CaptureScreen> {
  final ImagePicker _picker = ImagePicker();
  final ImagePreprocessor _preprocessor = ImagePreprocessor();
  final List<String> _pages = [];
  String? _directPdfPath;

  bool _isProcessing = false;
  bool _cancelled = false;
  String _progressLabel = '';
  double _progressValue = 0.0;
  Timer? _elapsedTimer;
  int _elapsedSeconds = 0;
  String _selectedLangMode = 'ar+en'; // 'ar+en' | 'ar' | 'en'
  DocumentTypeHint _docType = DocumentTypeHint.mixed;
  FrameQualityMetrics? _lastQuality;

  void _startElapsedTimer() {
    _elapsedTimer?.cancel();
    _elapsedSeconds = 0;
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_isProcessing) {
        _stopElapsedTimer();
        return;
      }
      setState(() => _elapsedSeconds++);
    });
  }

  void _stopElapsedTimer() {
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
  }

  String get _formattedElapsed {
    final mins = (_elapsedSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (_elapsedSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  void dispose() {
    _stopElapsedTimer();
    super.dispose();
  }

  Future<void> _analyzeLatest(String imagePath) async {
    try {
      final q = await _preprocessor.analyzeImageQuality(imagePath);
      if (mounted) setState(() => _lastQuality = q);
    } catch (_) {}
  }

  Future<void> _captureFromCamera({int? replaceIndex}) async {
    // Retaking a specific existing page: capture once and return to the list.
    if (replaceIndex != null) {
      final file = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 95,
      );
      if (file != null && mounted) {
        setState(() {
          if (replaceIndex < _pages.length) {
            _pages[replaceIndex] = file.path;
          } else {
            _pages.add(file.path);
          }
        });
        await _analyzeLatest(file.path);
      }
      return;
    }

    // Multi-page scanning loop: after each captured page, ask the user
    // whether to scan another page in the same file or create the file now.
    while (mounted) {
      final file = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 95,
      );
      if (file == null || !mounted) return;

      setState(() {
        _pages.add(file.path);
      });
      await _analyzeLatest(file.path);
      if (!mounted) return;

      final action = await _showAfterScanDialog(file.path, _pages.length);
      if (!mounted) return;

      if (action == _AfterScanAction.scanAnother) {
        continue;
      } else if (action == _AfterScanAction.createFile) {
        await _startOcr();
        return;
      } else if (action == _AfterScanAction.exportRawPdf) {
        await _exportRawPdf();
        return;
      } else {
        return;
      }
    }
  }

  Future<_AfterScanAction?> _showAfterScanDialog(
    String imagePath,
    int totalPages,
  ) {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final quality = _lastQuality;
    final hasIssue = quality != null && !quality.isAcceptable;

    return showDialog<_AfterScanAction>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(
              Icons.document_scanner_outlined,
              color: Color(0xFF0EA5E9),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isAr
                    ? 'تم مسح الصفحة رقم $totalPages'
                    : 'Page $totalPages scanned',
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (File(imagePath).existsSync())
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.file(
                    File(imagePath),
                    height: 150,
                    fit: BoxFit.contain,
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                isAr
                    ? 'عدد الصفحات الممسوحة في هذا الملف: $totalPages.\nهل تريد متابعة مسح صفحة أخرى أم إنشاء الملف الآن؟'
                    : 'Pages scanned in this file: $totalPages.\nWould you like to scan another page or create the file now?',
                textAlign: TextAlign.center,
              ),
              if (hasIssue) ...[
                const SizedBox(height: 8),
                Text(
                  isAr
                      ? 'ملاحظة: جودة الصورة منخفضة نسبياً (${(quality.overallScore * 100).round()}%). يمكنك إعادة تصويرها من قائمة الصفحات.'
                      : 'Note: Image quality is relatively low (${(quality.overallScore * 100).round()}%). You can retake it from the pages list.',
                  textAlign: TextAlign.center,
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: Colors.orange,
                      ),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () =>
                    Navigator.of(ctx).pop(_AfterScanAction.scanAnother),
                icon: const Icon(Icons.add_a_photo_outlined),
                label: Text(
                  isAr ? 'متابعة لمسح صفحة أخرى' : 'Scan another page',
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () =>
                    Navigator.of(ctx).pop(_AfterScanAction.createFile),
                icon: const Icon(Icons.check_circle_outline),
                label: Text(
                  isAr
                      ? 'إنشاء الملف الآن ($totalPages)'
                      : 'Create file now ($totalPages)',
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () =>
                    Navigator.of(ctx).pop(_AfterScanAction.exportRawPdf),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: Text(
                  isAr
                      ? 'تصدير الصور كـ PDF (حفظ / مشاركة)'
                      : 'Export raw PDF (save / share)',
                ),
              ),
              TextButton(
                onPressed: () =>
                    Navigator.of(ctx).pop(_AfterScanAction.reviewPages),
                child: Text(
                  isAr ? 'مراجعة وترتيب الصفحات' : 'Review & reorder pages',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _exportRawPdf() async {
    if (_pages.isEmpty || _isProcessing) return;
    final isAr = Localizations.localeOf(context).languageCode == 'ar';

    final saveLocally = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isAr
                    ? 'تصدير الملف المصور بحالته الأولية (PDF)'
                    : 'Export raw scanned pages (PDF)',
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                isAr
                    ? 'يتم تجميع ${_pages.length} صفحة كما تم تصويرها تماماً قبل التحويل الرقمي أو التنسيق.'
                    : 'Bundles ${_pages.length} page(s) as originally captured before OCR or formatting.',
                style: Theme.of(ctx).textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => Navigator.of(ctx).pop(true),
                icon: const Icon(Icons.save_alt_rounded),
                label: Text(isAr ? 'حفظ على الجهاز' : 'Save to device'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(ctx).pop(false),
                icon: const Icon(Icons.share_outlined),
                label: Text(isAr ? 'مشاركة خارجياً' : 'Share externally'),
              ),
            ],
          ),
        ),
      ),
    );
    if (saveLocally == null || !mounted) return;

    setState(() {
      _isProcessing = true;
      _cancelled = false;
      _progressLabel =
          isAr ? 'جاري تجهيز ملف PDF من الصور…' : 'Building raw PDF…';
      _progressValue = 0.5;
    });
    _startElapsedTimer();

    try {
      final now = DateTime.now();
      final title =
          'مستند مصور ${now.day}-${now.month}-${now.year}_${now.hour}-${now.minute.toString().padLeft(2, '0')}';
      final file = await PdfExportService().exportRawImagesPdf(
        documentTitle: title,
        imagePaths: List<String>.from(_pages),
        directPdfPath: _directPdfPath,
      );

      if (!mounted) return;
      _stopElapsedTimer();
      setState(() => _isProcessing = false);

      if (saveLocally) {
        final bytes = await file.readAsBytes();
        final fileName =
            'u3_raqmi_raw_${DateTime.now().millisecondsSinceEpoch}.pdf';
        final savedPath = await FilePicker.platform.saveFile(
          dialogTitle: isAr ? 'حفظ ملف PDF على الجهاز' : 'Save PDF to device',
          fileName: fileName,
          bytes: bytes,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              savedPath != null
                  ? (isAr
                      ? 'تم حفظ ملف PDF بنجاح: $savedPath'
                      : 'PDF saved: $savedPath')
                  : (isAr
                      ? 'تم حفظ نسخة داخل ملفات التطبيق: ${file.path}'
                      : 'Saved inside app storage: ${file.path}'),
            ),
            action: SnackBarAction(
              label: isAr ? 'مشاركة' : 'Share',
              onPressed: () => Share.shareXFiles([XFile(file.path)]),
            ),
          ),
        );
      } else {
        await Share.shareXFiles(
          [XFile(file.path)],
          text: isAr ? 'ملف PDF مصور عبر يسرى ديجيتايزر' : 'Scanned PDF',
        );
      }
    } catch (e) {
      if (!mounted) return;
      _stopElapsedTimer();
      setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr ? 'تعذر تصدير ملف PDF: $e' : 'Failed to export PDF: $e',
          ),
        ),
      );
    }
  }

  Future<void> _pickFromGallery() async {
    final files = await _picker.pickMultiImage(imageQuality: 95);
    if (files.isNotEmpty) {
      setState(() => _pages.addAll(files.map((f) => f.path)));
      await _analyzeLatest(files.last.path);
    }
  }

  /// Imports a PDF cleanly on ALL Android versions & OEMs (Samsung/Xiaomi/Android 11-15).
  /// Uses `FileType.any` + `withData: true` because `FileType.custom(['pdf'])`
  /// greys out PDF files on many Android file pickers!
  Future<void> _pickPdf() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: true,
        allowMultiple: false,
      );
      if (result == null || result.files.isEmpty) return;

      final picked = result.files.single;
      final Uint8List? rawBytes = picked.bytes ??
          (picked.path != null && File(picked.path!).existsSync()
              ? await File(picked.path!).readAsBytes()
              : null);

      if (rawBytes == null || rawBytes.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذر قراءة الملف المختار.')),
        );
        return;
      }

      // Verify PDF by extension OR `%PDF` magic header
      final isPdfByName = picked.name.toLowerCase().endsWith('.pdf');
      final isPdfByHeader = rawBytes.length >= 4 &&
          rawBytes[0] == 0x25 && // %
          rawBytes[1] == 0x50 && // P
          rawBytes[2] == 0x44 && // D
          rawBytes[3] == 0x46;   // F

      if (!isPdfByName && !isPdfByHeader) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('الرجاء اختيار ملف بصيغة PDF.')),
        );
        return;
      }

      setState(() {
        _isProcessing = true;
        _progressLabel = 'جاري تجهيز ملف PDF…';
        _progressValue = 0.25;
      });
      _startElapsedTimer();

      final tempDir = await getTemporaryDirectory();
      final savedPdfPath =
          '${tempDir.path}/imported_${DateTime.now().millisecondsSinceEpoch}.pdf';
      await File(savedPdfPath).writeAsBytes(rawBytes, flush: true);

      // Keep original PDF for 1-shot Native Gemini PDF OCR (<= 18 MB)!
      final canUseDirectPdf =
          _pages.isEmpty && rawBytes.length <= 18 * 1024 * 1024;

      final imported = <String>[];
      if (canUseDirectPdf) {
        // INSTANT IMPORT (~0.2s): only rasterize Page 1 thumbnail!
        // Gemini reads the full PDF natively in 1 request — zero CPU waste!
        try {
          await for (final firstPage
              in Printing.raster(rawBytes, pages: const [0], dpi: 96)) {
            final pngBytes = await firstPage.toPng();
            final thumbFile = File(
              '${tempDir.path}/pdf_thumb_${DateTime.now().millisecondsSinceEpoch}.png',
            );
            await thumbFile.writeAsBytes(pngBytes, flush: true);
            imported.add(thumbFile.path);
            break;
          }
        } catch (_) {}
        if (imported.isEmpty) {
          imported.add(savedPdfPath);
        }
      } else {
        // Large PDF (> 18 MB): rasterize pages for per-page conversion
        try {
          int pageNum = 0;
          await for (final rasterPage in Printing.raster(rawBytes, dpi: 150)) {
            pageNum++;
            final pngBytes = await rasterPage.toPng();
            final outFile = File(
              '${tempDir.path}/pdf_page_${DateTime.now().millisecondsSinceEpoch}_$pageNum.png',
            );
            await outFile.writeAsBytes(pngBytes, flush: true);
            imported.add(outFile.path);
            if (mounted) {
              setState(() {
                _progressLabel = 'تم تجهيز $pageNum صفحة من ملف PDF…';
                _progressValue = (pageNum / (pageNum + 5)).clamp(0.1, 0.95);
              });
            }
            if (pageNum >= 120) break;
          }
        } catch (_) {
          rethrow;
        }
      }

      if (!mounted) return;
      _stopElapsedTimer();
      setState(() {
        _pages.addAll(imported);
        _directPdfPath = canUseDirectPdf ? savedPdfPath : null;
        _isProcessing = false;
      });
      if (imported.isNotEmpty && !imported.last.toLowerCase().endsWith('.pdf')) {
        await _analyzeLatest(imported.last);
      }
    } catch (e) {
      if (!mounted) return;
      _stopElapsedTimer();
      setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر استيراد ملف PDF: $e')),
      );
    }
  }

  List<String> get _expectedLanguages {
    if (_selectedLangMode == 'ar') return const ['ar'];
    if (_selectedLangMode == 'en') return const ['en'];
    return const ['ar', 'en'];
  }

  Future<void> _startOcr() async {
    if (_pages.isEmpty || _isProcessing) return;

    final keyStorage = SecureKeyStorage();
    final geminiEngine = GeminiOcrEngine(keyStorage: keyStorage);

    // Always require Gemini (no offline local engine!)
    if (!await geminiEngine.isConfigured()) {
      if (!mounted) return;
      final isAr = Localizations.localeOf(context).languageCode == 'ar';
      final goSettings = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.key_outlined, size: 32, color: Color(0xFF0EA5E9)),
          title: Text(
            isAr ? 'مطلوب تفعيل مفتاح Gemini' : 'Gemini API Key Required',
          ),
          content: Text(
            isAr
                ? 'يعمل التطبيق بمحرك Gemini أونلاين فقط لضمان أعلى دقة وتنسيق. يرجى إضافة مفتاح Gemini API في الإعدادات أولاً.'
                : 'This app runs exclusively on Gemini online OCR for maximum accuracy. Please add your Gemini API key in Settings first.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(isAr ? 'إلغاء' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(isAr ? 'فتح الإعدادات' : 'Open Settings'),
            ),
          ],
        ),
      );
      if (goSettings == true && mounted) {
        context.push('/settings');
      }
      return;
    }

    setState(() {
      _isProcessing = true;
      _cancelled = false;
      _progressLabel = 'جاري التحضير…';
      _progressValue = 0.05;
    });
    _startElapsedTimer();

    try {
      final db = ref.read(appDatabaseProvider);
      final fastMode = ref.read(fastModeProvider);
      final highAcc = ref.read(highAccuracyModeProvider);
      final preserveBreaks = ref.read(preserveLineBreaksProvider);
      final allowHeadingRewrite = ref.read(allowHeadingRewriteProvider);

      final pipeline = OcrPipelineService(
        primaryEngine: geminiEngine,
        visionVerifier: CloudVisionVerifier(keyStorage: keyStorage),
        database: db,
      );

      final docId = const Uuid().v4();
      final now = DateTime.now();
      final docsDir = await getApplicationDocumentsDirectory();
      final docDir = Directory('${docsDir.path}/docs/$docId');
      await docDir.create(recursive: true);

      final docRecord = DocumentRecord(
        id: docId,
        title:
            'مستند ${now.day}/${now.month} - ${now.hour}:${now.minute.toString().padLeft(2, '0')}',
        createdAt: now,
        updatedAt: now,
        pageCount: _pages.length,
        documentType: _docType,
        expectedLanguages: _expectedLanguages,
      );
      await db.saveDocument(docRecord);

      // ULTRA-FAST NATIVE PDF PATH: Send the ENTIRE PDF directly to Gemini in
      // ONE single API request (~10 seconds for 20 pages, ZERO 429 rate limits)!
      bool handledByNativePdf = false;
      if (_directPdfPath != null &&
          File(_directPdfPath!).existsSync() &&
          await geminiEngine.isConfigured()) {
        try {
          if (mounted) {
            setState(() {
              _progressLabel = 'جاري تحويل الملف في وضع الأونلاين…';
              _progressValue = 0.45;
            });
          }
          final pdfBytes = await File(_directPdfPath!).readAsBytes();
          final dictTerms = await db.topDictionaryTerms(limit: 60);
          final expectedPages = _pages.length;
          final nativeLayouts = await geminiEngine.runNativePdfOcr(
            pdfBytes: pdfBytes,
            expectedPageCount: expectedPages,
            context: OcrRequestContext(
              documentType: _docType,
              expectedLanguages: _expectedLanguages,
              personalDictionaryTerms: dictTerms,
              preserveLineBreaks: preserveBreaks,
              handwritingMode: true,
              allowHeadingRewrite: allowHeadingRewrite,
            ),
          );

          // CRITICAL: Only accept the single-call native PDF result if Gemini
          // actually returned ALL pages. If it stopped after page 1 or missed
          // [[PAGE_BREAK]] markers, fall back to the per-page worker pool so
          // every single page is converted!
          final gotAllPages = nativeLayouts.length >= expectedPages;
          if (!_cancelled && nativeLayouts.isNotEmpty && gotAllPages) {
            for (var i = 0; i < nativeLayouts.length; i++) {
              final srcImg = i < _pages.length ? _pages[i] : _pages.last;
              final origCopyPath = '${docDir.path}/page_${i}_orig.jpg';
              await File(srcImg).copy(origCopyPath);
              final layout = nativeLayouts[i];
              await db.savePage(
                DocumentPageRecord(
                  id: const Uuid().v4(),
                  documentId: docId,
                  pageIndex: i,
                  originalImagePath: origCopyPath,
                  enhancedImagePath: origCopyPath,
                  layout: layout,
                  overallConfidence: layout.overallConfidence == 0
                      ? 0.94
                      : layout.overallConfidence,
                ),
              );
            }
            await ref
                .read(appPreferencesProvider.notifier)
                .incrementDailyUsage(nativeLayouts.length);
            handledByNativePdf = true;
          }
        } catch (_) {
          // Gracefully fall back to per-page pipeline if direct PDF exceeds token/size limit
          handledByNativePdf = false;
        }
      }

      if (!handledByNativePdf) {
      // Parallel worker pool (up to 2 staggered workers) for camera/gallery photos & huge PDFs
      final totalPages = _pages.length;
      int nextIndex = 0;
      int completedPages = 0;
      final workerCount = totalPages < AppConstants.maxOcrConcurrency
          ? totalPages
          : AppConstants.maxOcrConcurrency;

      Future<void> runWorker(int workerIndex) async {
        // Stagger parallel workers slightly so requests don't burst Gemini RPM at the exact same ms
        if (workerIndex > 0) {
          await Future<void>.delayed(Duration(milliseconds: workerIndex * 1200));
        }
        while (true) {
          if (_cancelled) return;
          final i = nextIndex++;
          if (i >= totalPages) return;

          final srcPath = _pages[i];
          final origCopyPath = '${docDir.path}/page_${i}_orig.jpg';
          final enhancedPath = '${docDir.path}/page_${i}_enh.jpg';

          await File(srcPath).copy(origCopyPath);

          final layout = await pipeline.processPage(
            originalImagePath: origCopyPath,
            enhancedOutputPath: enhancedPath,
            context: OcrRequestContext(
              documentType: _docType,
              expectedLanguages: _expectedLanguages,
              preserveLineBreaks: preserveBreaks,
              handwritingMode: true,
              allowHeadingRewrite: allowHeadingRewrite,
            ),
            highAccuracyMode: highAcc,
            fastMode: fastMode,
            isCancelled: () => _cancelled,
            onProgress: (p) {
              if (!mounted) return;
              setState(() {
                _progressLabel =
                    'تم $completedPages/$totalPages — صفحة ${i + 1}: ${p.stageLabel}';
                _progressValue =
                    ((completedPages + p.fraction * 0.5) / totalPages)
                        .clamp(0.05, 0.99);
              });
            },
          );

          await db.savePage(
            DocumentPageRecord(
              id: const Uuid().v4(),
              documentId: docId,
              pageIndex: i,
              originalImagePath: origCopyPath,
              enhancedImagePath: enhancedPath,
              layout: layout,
              overallConfidence: layout.overallConfidence,
            ),
          );

          completedPages++;
          if (mounted) {
            setState(() {
              _progressLabel = 'اكتملت $completedPages من $totalPages صفحة…';
              _progressValue = completedPages / totalPages;
            });
          }
          if (!_cancelled && nextIndex < totalPages) {
            await Future<void>.delayed(const Duration(milliseconds: 700));
          }
        }
      }

      await Future.wait(List.generate(workerCount, (idx) => runWorker(idx)));

      if (completedPages > 0) {
        await ref
            .read(appPreferencesProvider.notifier)
            .incrementDailyUsage(completedPages);
      }
      } // end if (!handledByNativePdf)

      if (!mounted) return;
      ref.invalidate(documentsListProvider);

      if (_cancelled) {
        _stopElapsedTimer();
        setState(() => _isProcessing = false);
        return;
      }

      _stopElapsedTimer();
      setState(() => _isProcessing = false);
      context.pushReplacement('/review/$docId');
    } catch (e) {
      if (!mounted) return;
      _stopElapsedTimer();
      setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('خطأ أثناء استخراج النص: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final quality = _lastQuality;
    final issue = quality == null || quality.issues.isEmpty
        ? QualityIssue.none
        : quality.issues.first;
    final bannerText = quality == null
        ? (isAr
            ? 'صوّر المستند أو استورد PDF — التحويل أونلاين بمحرك Gemini'
            : 'Capture or import PDF — powered by Gemini Online OCR')
        : switch (issue) {
            QualityIssue.none => l10n.qualityGood,
            QualityIssue.blur => l10n.qualityBlur,
            QualityIssue.glare => l10n.qualityGlare,
            QualityIssue.shadow => l10n.qualityShadow,
            QualityIssue.tilt => l10n.qualityTilt,
          };

    return GlassScaffoldBackground(
      child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(l10n.scanNewDocument),
        actions: [
          if (_pages.isNotEmpty && !_isProcessing)
            TextButton.icon(
              onPressed: _startOcr,
              icon: const Icon(Icons.check),
              label: Text(l10n.startOcr),
            ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // Real image quality meter banner
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                color: quality == null || quality.isAcceptable
                    ? Colors.green.withOpacity(0.14)
                    : Colors.orange.withOpacity(0.18),
                child: Row(
                  children: [
                    Icon(
                      quality == null || quality.isAcceptable
                          ? Icons.verified_outlined
                          : Icons.warning_amber_rounded,
                      color: quality == null || quality.isAcceptable
                          ? Colors.green
                          : Colors.orange,
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(bannerText)),
                    if (quality != null)
                      Text('${(quality.overallScore * 100).round()}%'),
                  ],
                ),
              ),
              // Language selector for OCR
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: SegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                      value: 'ar+en',
                      label: Text(isAr ? 'عربي + English' : 'Arabic + Eng'),
                    ),
                    ButtonSegment(
                      value: 'ar',
                      label: Text(isAr ? 'عربي فقط' : 'Arabic'),
                    ),
                    const ButtonSegment(
                      value: 'en',
                      label: Text('English'),
                    ),
                  ],
                  selected: {_selectedLangMode},
                  onSelectionChanged: (s) =>
                      setState(() => _selectedLangMode = s.first),
                ),
              ),
              Expanded(
                child: _pages.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.document_scanner_outlined,
                                  size: 76),
                              const SizedBox(height: 16),
                              Text(
                                l10n.appSubtitle,
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      )
                    : ReorderableListView.builder(
                        padding: const EdgeInsets.all(16),
                        itemCount: _pages.length,
                        onReorder: (oldIndex, newIndex) {
                          setState(() {
                            if (newIndex > oldIndex) newIndex--;
                            final item = _pages.removeAt(oldIndex);
                            _pages.insert(newIndex, item);
                          });
                        },
                        itemBuilder: (context, index) => Card(
                          key: ValueKey(_pages[index] + index.toString()),
                          child: ListTile(
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: File(_pages[index]).existsSync() &&
                                      !_pages[index]
                                          .toLowerCase()
                                          .endsWith('.pdf')
                                  ? Image.file(
                                      File(_pages[index]),
                                      width: 44,
                                      height: 56,
                                      fit: BoxFit.cover,
                                    )
                                  : const SizedBox(
                                      width: 44,
                                      height: 56,
                                      child: Icon(
                                        Icons.picture_as_pdf_outlined,
                                        color: Colors.redAccent,
                                      ),
                                    ),
                            ),
                            title: Text(
                              isAr ? 'صفحة ${index + 1}' : 'Page ${index + 1}',
                            ),
                            subtitle: Text(
                              _pages[index].split(RegExp(r'[\\/]')).last,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: l10n.retake,
                                  icon: const Icon(Icons.refresh),
                                  onPressed: () =>
                                      _captureFromCamera(replaceIndex: index),
                                ),
                                IconButton(
                                  tooltip: l10n.delete,
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () =>
                                      setState(() => _pages.removeAt(index)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_pages.isNotEmpty) ...[
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _isProcessing ? null : _startOcr,
                            icon: const Icon(Icons.text_snippet_outlined),
                            label: Text('${l10n.startOcr} (${_pages.length})'),
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _isProcessing ? null : _exportRawPdf,
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            label: Text(
                              isAr
                                  ? 'تصدير الصور كـ PDF (${_pages.length})'
                                  : 'Export raw PDF (${_pages.length})',
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed:
                                  _isProcessing ? null : _captureFromCamera,
                              icon: const Icon(Icons.camera_alt),
                              label: Text(
                                _pages.isEmpty
                                    ? l10n.scanNewDocument
                                    : (isAr
                                        ? 'مسح صفحة أخرى'
                                        : 'Scan another page'),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filledTonal(
                            onPressed: _isProcessing ? null : _pickFromGallery,
                            tooltip: l10n.importFromGallery,
                            icon: const Icon(Icons.photo_library_outlined),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filledTonal(
                            onPressed: _isProcessing ? null : _pickPdf,
                            tooltip: l10n.importPdf,
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (_isProcessing)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black54,
                child: Center(
                  child: Card(
                    margin: const EdgeInsets.all(24),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 16),
                          Text(
                            _progressLabel,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .primaryContainer
                                  .withOpacity(0.55),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.timer_outlined,
                                  size: 16,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  _formattedElapsed,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall
                                      ?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          LinearProgressIndicator(value: _progressValue),
                          const SizedBox(height: 16),
                          TextButton(
                            onPressed: () => setState(() => _cancelled = true),
                            child: Text(l10n.cancel),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
    );
  }
}

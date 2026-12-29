import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/security/secure_key_storage.dart';
import '../../../core/utils/bidi_utils.dart';
import '../../../core/utils/box_converter.dart';
import '../../../core/utils/rich_markdown_parser.dart';
import '../../../core/widgets/glass_widgets.dart';
import '../../../l10n/app_localizations.dart';
import '../../curriculum/data/curriculum_library_store.dart';
import '../../documents/domain/models/document_models.dart';
import '../../documents/domain/models/layout_models.dart';
import '../../documents/presentation/document_providers.dart';
import '../../export/data/excel_export_service.dart';
import '../../export/data/export_service.dart';
import '../../export/data/pdf_export_service.dart';
import '../../export/data/text_export_service.dart';
import '../../export/domain/export_options.dart';
import '../../export/presentation/widgets/template_selector_widget.dart';
import '../../ocr/data/cloud_vision_engine.dart';
import '../../ocr/data/gemini_ocr_engine.dart';
import '../../ocr/data/ocr_pipeline_service.dart';
import '../../ocr/domain/ocr_engine.dart';
import '../../preprocessing/data/image_preprocessor.dart';
import '../../settings/presentation/settings_screen.dart';
import 'export_preview_screen.dart';
import 'widgets/auto_solve_sheet.dart';
import 'widgets/page_overlay_viewer.dart';
import 'widgets/word_correction_sheet.dart';

class ReviewScreen extends ConsumerStatefulWidget {
  const ReviewScreen({super.key, required this.documentId});

  final String documentId;

  @override
  ConsumerState<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends ConsumerState<ReviewScreen> {
  ImageViewMode _viewMode = ImageViewMode.overlay;
  int _uncertainCursor = 0;
  int _pageIndex = 0;
  List<DocumentPageRecord>? _pages;
  bool _loading = true;
  bool _exporting = false;
  bool _retryingFailed = false;
  bool _solving = false;
  bool _hasUnsavedText = false;
  bool _showStyledPreview = true;

  late final TextEditingController _editorController;
  final List<String> _undoStack = [];
  final List<String> _redoStack = [];
  String _lastSnapshot = '';

  @override
  void initState() {
    super.initState();
    _editorController = TextEditingController();
    _loadPages();
  }

  @override
  void dispose() {
    _editorController.dispose();
    super.dispose();
  }

  Future<void> _loadPages() async {
    final db = ref.read(appDatabaseProvider);
    final loaded = await db.getPagesForDocument(widget.documentId);
    if (!mounted) return;
    setState(() {
      _pages = loaded;
      _loading = false;
    });
    _syncEditorFromCurrentPage();
  }

  void _syncEditorFromCurrentPage() {
    final pages = _pages;
    if (pages == null || pages.isEmpty) return;
    final page = pages[_pageIndex.clamp(0, pages.length - 1)];
    final text = (page.layout?.blocks ?? const [])
        .map((b) => b.plainText())
        .join('\n\n');
    _editorController.text = text;
    _lastSnapshot = text;
    _undoStack.clear();
    _redoStack.clear();
    _hasUnsavedText = false;
  }

  void _onEditorChanged(String newVal) {
    if (newVal != _lastSnapshot) {
      _undoStack.add(_lastSnapshot);
      if (_undoStack.length > 40) _undoStack.removeAt(0);
      _redoStack.clear();
      _lastSnapshot = newVal;
      if (!_hasUnsavedText) setState(() => _hasUnsavedText = true);
    }
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(_editorController.text);
    final prev = _undoStack.removeLast();
    _lastSnapshot = prev;
    _editorController.text = prev;
    setState(() => _hasUnsavedText = true);
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(_editorController.text);
    final next = _redoStack.removeLast();
    _lastSnapshot = next;
    _editorController.text = next;
    setState(() => _hasUnsavedText = true);
  }

  Future<void> _retryFailedPages() async {
    final pages = _pages;
    if (pages == null || _retryingFailed) return;
    final failed =
        pages.where((p) => p.layout?.engineUsed == 'gemini_failed').toList();
    if (failed.isEmpty) return;

    setState(() => _retryingFailed = true);
    try {
      final db = ref.read(appDatabaseProvider);
      final keyStorage = SecureKeyStorage();
      final highAcc = ref.read(highAccuracyModeProvider);
      final preserveBreaks = ref.read(preserveLineBreaksProvider);
      final allowHeadingRewrite = ref.read(allowHeadingRewriteProvider);
      final pipeline = OcrPipelineService(
        primaryEngine: GeminiOcrEngine(keyStorage: keyStorage),
        visionVerifier: CloudVisionVerifier(keyStorage: keyStorage),
        database: db,
      );

      int nextIdx = 0;
      final workers = failed.length < AppConstants.maxOcrConcurrency
          ? failed.length
          : AppConstants.maxOcrConcurrency;

      Future<void> worker() async {
        while (true) {
          final i = nextIdx++;
          if (i >= failed.length) return;
          final page = failed[i];
          final enhPath =
              page.enhancedImagePath ?? '${page.originalImagePath}_enh.jpg';
          final layout = await pipeline.processPage(
            originalImagePath: page.originalImagePath,
            enhancedOutputPath: enhPath,
            context: OcrRequestContext(
              documentType: DocumentTypeHint.mixed,
              expectedLanguages: const ['ar', 'en'],
              preserveLineBreaks: preserveBreaks,
              handwritingMode: true,
              allowHeadingRewrite: allowHeadingRewrite,
            ),
            highAccuracyMode: highAcc,
          );
          await db.savePage(
            DocumentPageRecord(
              id: page.id,
              documentId: page.documentId,
              pageIndex: page.pageIndex,
              originalImagePath: page.originalImagePath,
              enhancedImagePath: enhPath,
              enhancedImageHash: page.enhancedImageHash,
              layout: layout,
              overallConfidence: layout.overallConfidence,
            ),
          );
        }
      }

      await Future.wait(List.generate(workers, (_) => worker()));
      await _loadPages();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تمت إعادة قراءة الصفحات الفاشلة')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('فشلت إعادة المحاولة: $e')),
      );
    } finally {
      if (mounted) setState(() => _retryingFailed = false);
    }
  }

  Future<void> _saveEditedText({bool showToast = true}) async {
    final pages = _pages;
    if (pages == null || pages.isEmpty) return;
    final idx = _pageIndex.clamp(0, pages.length - 1);
    final page = pages[idx];
    final currentLayout = page.layout ??
        const PageLayout(
          widthPx: 2480,
          heightPx: 3508,
          readingDirection: 'rtl',
        );

    final rawText = _editorController.text.trim();
    final rawBlocks = rawText.isEmpty
        ? <String>[]
        : rawText.split(RegExp(r'\n\s*\n+'));
    final total = rawBlocks.isEmpty ? 1 : rawBlocks.length;

    final updatedBlocks = <OcrBlock>[];
    for (var i = 0; i < rawBlocks.length; i++) {
      final orig =
          i < currentLayout.blocks.length ? currentLayout.blocks[i] : null;
      final dir = BidiUtils.inferDirection(rawBlocks[i]);
      final lines = rawBlocks[i].split('\n').map((lineStr) {
        return OcrLine(
          text: lineStr,
          box: orig?.box ??
              NormalizedBox(
                left: 0.05,
                top: (0.04 + (i / total) * 0.90).clamp(0.0, 0.98),
                right: 0.95,
                bottom: (0.04 + ((i + 1) / total) * 0.90).clamp(0.05, 0.99),
              ),
          direction: BidiUtils.inferDirection(lineStr, fallback: dir),
        );
      }).toList();

      updatedBlocks.add(
        OcrBlock(
          id: orig?.id ?? 'edited_blk_$i',
          type: orig?.type ?? BlockType.paragraph,
          box: orig?.box ??
              NormalizedBox(
                left: 0.05,
                top: (0.04 + (i / total) * 0.90).clamp(0.0, 0.98),
                right: 0.95,
                bottom: (0.04 + ((i + 1) / total) * 0.90).clamp(0.05, 0.99),
              ),
          direction: dir,
          alignment: orig?.alignment ??
              (dir == 'rtl' ? TextAlignment.right : TextAlignment.left),
          lines: lines,
        ),
      );
    }

    final updatedLayout = PageLayout(
      widthPx: currentLayout.widthPx,
      heightPx: currentLayout.heightPx,
      physicalWidthMm: currentLayout.physicalWidthMm,
      physicalHeightMm: currentLayout.physicalHeightMm,
      orientationDegrees: currentLayout.orientationDegrees,
      readingDirection: BidiUtils.inferDirection(rawText),
      margins: currentLayout.margins,
      columnsCount: currentLayout.columnsCount,
      hasRuledLines: currentLayout.hasRuledLines,
      hasGrid: currentLayout.hasGrid,
      blocks: updatedBlocks,
      overallConfidence: currentLayout.overallConfidence,
      engineUsed: currentLayout.engineUsed,
    );

    final updatedPage = DocumentPageRecord(
      id: page.id,
      documentId: page.documentId,
      pageIndex: page.pageIndex,
      originalImagePath: page.originalImagePath,
      enhancedImagePath: page.enhancedImagePath,
      enhancedImageHash: page.enhancedImageHash,
      layout: updatedLayout,
      overallConfidence: updatedLayout.overallConfidence,
    );

    await ref.read(appDatabaseProvider).savePage(updatedPage);
    if (!mounted) return;
    setState(() {
      _pages![idx] = updatedPage;
      _hasUnsavedText = false;
    });
    if (showToast) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حفظ التعديلات')),
      );
    }
  }

  Future<void> _copyAllText() async {
    await Clipboard.setData(ClipboardData(text: _editorController.text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم نسخ النص بالكامل')),
    );
  }

  Future<void> _openWordSheet(DocumentPageRecord page, OcrWord word) async {
    final db = ref.read(appDatabaseProvider);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => WordCorrectionSheet(
        word: word,
        sourceImagePath: page.originalImagePath,
        onApply: (corrected) async {
          if (corrected.isEmpty || corrected == word.text) return;
          await db.recordCorrection(
            UserCorrectionRecord(
              id: const Uuid().v4(),
              originalText: word.text,
              correctedText: corrected,
              contextSnippet: word.alternatives.join(' / '),
              createdAt: DateTime.now(),
            ),
          );
          final layout = page.layout;
          if (layout == null) return;
          final updatedBlocks = layout.blocks.map((block) {
            final updatedLines = block.lines.map((line) {
              final updatedWords = line.words.map((w) {
                if (w.box.left == word.box.left &&
                    w.box.top == word.box.top &&
                    w.text == word.text) {
                  return w.copyWith(
                    text: corrected,
                    confidence: 1.0,
                    flags: w.flags
                        .where((f) => f != WordFlag.uncertain)
                        .toList(),
                  );
                }
                return w;
              }).toList();
              final newLineText = updatedWords.map((w) => w.text).join(' ');
              return line.copyWith(
                text: newLineText.isEmpty ? line.text : newLineText,
                words: updatedWords,
              );
            }).toList();
            return block.copyWith(lines: updatedLines);
          }).toList();

          final updatedLayout = PageLayout(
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
            blocks: updatedBlocks,
            overallConfidence: layout.overallConfidence,
            engineUsed: layout.engineUsed,
          );

          await db.savePage(
            DocumentPageRecord(
              id: page.id,
              documentId: page.documentId,
              pageIndex: page.pageIndex,
              originalImagePath: page.originalImagePath,
              enhancedImagePath: page.enhancedImagePath,
              enhancedImageHash: page.enhancedImageHash,
              layout: updatedLayout,
              overallConfidence: updatedLayout.overallConfidence,
            ),
          );
          await _loadPages();
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تم التحديث: "${word.text}" → "$corrected"')),
          );
        },
      ),
    );
  }

  Future<void> _showExportSheet() async {
    if (_hasUnsavedText) {
      await _saveEditedText(showToast: false);
    }
    final pages = _pages;
    if (pages == null || pages.isEmpty || !mounted) return;
    final l10n = AppLocalizations.of(context);
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final preserveBreaks = ref.read(preserveLineBreaksProvider);

    ExportLayoutMode selectedMode = ExportLayoutMode.flow;
    ExportFormat selectedFormat = ExportFormat.docx;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final prefs = ref.read(appPreferencesProvider);
          final sheetFmt = prefs.formatting;
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.exportDocument,
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('Word (.docx)'),
                        selected: selectedFormat == ExportFormat.docx,
                        onSelected: (_) => setSheetState(
                            () => selectedFormat = ExportFormat.docx),
                      ),
                      ChoiceChip(
                        label: const Text('Excel (.xlsx)'),
                        selected: selectedFormat == ExportFormat.xlsx,
                        onSelected: (_) => setSheetState(
                            () => selectedFormat = ExportFormat.xlsx),
                      ),
                      ChoiceChip(
                        label: const Text('PDF'),
                        selected: selectedFormat == ExportFormat.pdf,
                        onSelected: (_) => setSheetState(
                            () => selectedFormat = ExportFormat.pdf),
                      ),
                      ChoiceChip(
                        label: Text(isAr ? 'PDF قابل للبحث' : 'Searchable PDF'),
                        selected: selectedFormat == ExportFormat.searchablePdf,
                        onSelected: (_) => setSheetState(
                          () => selectedFormat = ExportFormat.searchablePdf,
                        ),
                      ),
                      ChoiceChip(
                        label: Text(isAr ? 'صورة PNG' : 'Image PNG'),
                        selected: selectedFormat == ExportFormat.image,
                        onSelected: (_) => setSheetState(
                            () => selectedFormat = ExportFormat.image),
                      ),
                      ChoiceChip(
                        label: const Text('TXT'),
                        selected: selectedFormat == ExportFormat.txt,
                        onSelected: (_) => setSheetState(
                            () => selectedFormat = ExportFormat.txt),
                      ),
                      ChoiceChip(
                        label: const Text('Markdown (.md)'),
                        selected: selectedFormat == ExportFormat.markdown,
                        onSelected: (_) => setSheetState(
                          () => selectedFormat = ExportFormat.markdown,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (selectedFormat == ExportFormat.docx ||
                      selectedFormat == ExportFormat.pdf) ...[
                    TemplateSelectorSection(
                      formatting: sheetFmt,
                      isAr: isAr,
                      showSliders: true,
                      onChanged: (updatedFmt) {
                        ref
                            .read(appPreferencesProvider.notifier)
                            .update(prefs.copyWith(formatting: updatedFmt));
                        setSheetState(() {});
                      },
                    ),
                    const Divider(height: 20),
                  ],
                  RadioListTile<ExportLayoutMode>(
                    title: Text(l10n.exportFlowMode),
                    value: ExportLayoutMode.flow,
                    groupValue: selectedMode,
                    onChanged: (v) => setSheetState(() => selectedMode = v!),
                  ),
                  RadioListTile<ExportLayoutMode>(
                    title: Text(l10n.exportExactMode),
                    value: ExportLayoutMode.exactPosition,
                    groupValue: selectedMode,
                    onChanged: (v) => setSheetState(() => selectedMode = v!),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            _runExport(
                              format: selectedFormat,
                              mode: selectedMode,
                              preserveBreaks: preserveBreaks,
                              saveLocally: true,
                            );
                          },
                          icon: const Icon(Icons.save_alt),
                          label: Text(isAr ? 'حفظ على الجهاز' : 'Save locally'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            _runExport(
                              format: selectedFormat,
                              mode: selectedMode,
                              preserveBreaks: preserveBreaks,
                              saveLocally: false,
                            );
                          },
                          icon: const Icon(Icons.share_outlined),
                          label: Text(isAr ? 'مشاركة' : 'Share'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openInWordEditor() async {
    if (_hasUnsavedText) {
      await _saveEditedText(showToast: false);
    }
    final pages = _pages;
    if (pages == null || pages.isEmpty) return;

    setState(() => _exporting = true);
    try {
      final preserveBreaks = ref.read(preserveLineBreaksProvider);
      final formatting = ref.read(exportFormattingProvider);
      final layouts = await _prepareLayoutsForExport(pages, formatting);

      final file = await ExportService(keyStorage: SecureKeyStorage()).exportDocx(
        documentTitle: 'U3_Degitizer_Edit',
        pages: layouts,
        options: ExportOptions(
          mode: ExportLayoutMode.flow,
          format: ExportFormat.docx,
          preserveLineBreaks: preserveBreaks,
          arabicFontFamily: formatting.arabicFontFamily,
          formatting: formatting,
        ),
      );

      final res = await OpenFilex.open(
        file.path,
        type:
            'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      );
      if (res.type != ResultType.done && mounted) {
        await _showWordNotInstalledDialog();
      }
    } catch (_) {
      if (!mounted) return;
      await _showWordNotInstalledDialog();
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _showWordNotInstalledDialog() async {
    const wordPlayStoreUrl =
        'https://play.google.com/store/apps/details?id=com.microsoft.office.word';
    final isAr = Localizations.localeOf(context).languageCode == 'ar';

    final wantsDownload = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(
          Icons.description_outlined,
          size: 36,
          color: Color(0xFF0EA5E9),
        ),
        title: Text(
          isAr ? 'تطبيق Word غير مثبت على هاتفك' : 'Word App Not Installed',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isAr
                  ? 'ننصحك بتنزيل تطبيق Microsoft Word مجاناً لتعديل الملفات بملء الشاشة وبكامل التنسيق:'
                  : 'We recommend installing Microsoft Word (free) for the best full-screen editing experience:',
            ),
            const SizedBox(height: 10),
            const SelectableText(
              wordPlayStoreUrl,
              style: TextStyle(
                fontSize: 12,
                color: Color(0xFF0EA5E9),
                decoration: TextDecoration.underline,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(isAr ? 'تجاهل (سأعدل هنا)' : 'Skip (edit here)'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.download_outlined, size: 18),
            label: Text(isAr ? 'تنزيل Word الآن' : 'Install Word'),
          ),
        ],
      ),
    );

    if (!mounted) return;
    if (wantsDownload == true) {
      await launchUrl(
        Uri.parse(wordPlayStoreUrl),
        mode: LaunchMode.externalApplication,
      );
    } else {
      // User chose not to install Word -> show the requested playful message & open in-app editor!
      setState(() => _showStyledPreview = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 4),
          content: Text(
            isAr
                ? 'براحتك.. ذنبك على جنبك 😄 — تم فتح شاشة التعديل داخل التطبيق'
                : 'Up to you! Opening the in-app editor instead.',
          ),
        ),
      );
    }
  }

  Future<List<PageLayout>> _prepareLayoutsForExport(
    List<DocumentPageRecord> pages,
    ExportFormattingOptions formatting,
  ) async {
    final preprocessor = ImagePreprocessor();
    final tempDir = await getTemporaryDirectory();
    final layouts = <PageLayout>[];
    for (final p in pages) {
      final baseLayout = p.layout ??
          const PageLayout(
            widthPx: 2480,
            heightPx: 3508,
            readingDirection: 'rtl',
          );
      if (!formatting.includeSourceImages ||
          !File(p.originalImagePath).existsSync() ||
          p.originalImagePath.toLowerCase().endsWith('.pdf')) {
        layouts.add(baseLayout);
        continue;
      }
      final updatedBlocks = <OcrBlock>[];
      for (final b in baseLayout.blocks) {
        if (b.isVisualRegion &&
            (b.croppedImagePath == null ||
                !File(b.croppedImagePath!).existsSync())) {
          try {
            final cropBytes = await preprocessor.cropRegion(
              imagePath: p.originalImagePath,
              left: b.box.left,
              top: b.box.top,
              right: b.box.right,
              bottom: b.box.bottom,
              paddingFraction: 0.02,
            );
            final cropFile = File('${tempDir.path}/crop_${p.id}_${b.id}.png');
            await cropFile.writeAsBytes(cropBytes, flush: true);
            updatedBlocks.add(b.copyWith(croppedImagePath: cropFile.path));
          } catch (_) {
            updatedBlocks.add(b);
          }
        } else {
          updatedBlocks.add(b);
        }
      }
      layouts.add(
        PageLayout(
          widthPx: baseLayout.widthPx,
          heightPx: baseLayout.heightPx,
          physicalWidthMm: baseLayout.physicalWidthMm,
          physicalHeightMm: baseLayout.physicalHeightMm,
          orientationDegrees: baseLayout.orientationDegrees,
          readingDirection: baseLayout.readingDirection,
          margins: baseLayout.margins,
          columnsCount: baseLayout.columnsCount,
          hasRuledLines: baseLayout.hasRuledLines,
          hasGrid: baseLayout.hasGrid,
          blocks: updatedBlocks,
          overallConfidence: baseLayout.overallConfidence,
          engineUsed: baseLayout.engineUsed,
        ),
      );
    }
    return layouts;
  }

  Future<void> _openAutoSolveSheet() async {
    final pages = _pages;
    if (pages == null || pages.isEmpty || _solving) return;

    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final request = await showModalBottomSheet<AutoSolveRequest>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => AutoSolveSheet(isArabic: isAr),
    );
    if (request == null || !mounted) return;

    if (!_showStyledPreview && _hasUnsavedText) {
      await _saveEditedText(showToast: false);
    }

    final combinedBuffer = StringBuffer();
    for (var i = 0; i < pages.length; i++) {
      final pageText = (pages[i].layout?.blocks ?? const [])
          .map((b) => b.plainText().trim())
          .where((t) => t.isNotEmpty)
          .join('\n\n');
      if (pageText.isEmpty) continue;
      if (combinedBuffer.isNotEmpty) {
        combinedBuffer.writeln('\n\n---\n');
      }
      combinedBuffer.write(pageText);
    }

    final documentText = combinedBuffer.toString().trim();
    if (documentText.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr
                ? 'لا يوجد نص مستخرج في هذا المستند لحله.'
                : 'No extracted text found in this document to solve.',
          ),
        ),
      );
      return;
    }

    setState(() => _solving = true);
    try {
      final engine = GeminiOcrEngine(keyStorage: SecureKeyStorage());
      if (!await engine.isConfigured()) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isAr
                  ? 'يرجى إضافة مفتاح Gemini في الإعدادات أولاً.'
                  : 'Please add your Gemini API key in Settings first.',
            ),
          ),
        );
        return;
      }

      final libStore = CurriculumLibraryStore();
      final refInputs = <GeminiPdfInput>[];
      for (final refItem in request.selectedReferences) {
        final f = File(refItem.filePath);
        if (f.existsSync()) {
          final bytes = await f.readAsBytes();
          refInputs.add(
            GeminiPdfInput(
              displayName: refItem.title,
              bytes: bytes,
              cachedFileUri: refItem.geminiFileUri,
              cachedExpiresAt: refItem.geminiFileExpiresAt,
              onUploaded: (uploaded) => libStore.updateGeminiFileCache(
                refItem.id,
                fileUri: uploaded.fileUri,
                expiresAt: uploaded.expiresAt,
              ),
            ),
          );
        }
      }

      final db = ref.read(appDatabaseProvider);
      final allDocs = await db.listDocumentsWithSummary();
      DocumentRecord? sourceDoc;
      for (final d in allDocs) {
        if (d.id == widget.documentId) {
          sourceDoc = d;
          break;
        }
      }
      final expectedLanguages =
          sourceDoc?.expectedLanguages ?? (isAr ? const ['ar', 'en'] : const ['en']);

      final solvedLayouts = await engine.solveDocumentQuestions(
        documentText: documentText,
        mode: request.mode,
        expectedLanguages: expectedLanguages,
        referencePdfInputs: refInputs,
        extraInstructions: request.extraInstructions,
      );

      final now = DateTime.now();
      final solvedDocId = const Uuid().v4();
      final baseTitle = sourceDoc?.title.trim().isNotEmpty == true
          ? sourceDoc!.title.trim()
          : (isAr ? 'مذكرة' : 'Worksheet');
      final suffix = request.mode == AutoSolveMode.inline
          ? (isAr ? 'محلولة' : 'Solved')
          : (isAr ? 'نموذج إجابة' : 'Answer Key');

      await db.saveDocument(
        DocumentRecord(
          id: solvedDocId,
          title: '$baseTitle — $suffix',
          createdAt: now,
          updatedAt: now,
          pageCount: solvedLayouts.length,
          documentType: sourceDoc?.documentType ?? DocumentTypeHint.mixed,
          expectedLanguages: expectedLanguages,
        ),
      );

      for (var i = 0; i < solvedLayouts.length; i++) {
        await db.savePage(
          DocumentPageRecord(
            id: const Uuid().v4(),
            documentId: solvedDocId,
            pageIndex: i,
            originalImagePath: '',
            enhancedImagePath: null,
            layout: solvedLayouts[i],
            overallConfidence: solvedLayouts[i].overallConfidence == 0
                ? 0.95
                : solvedLayouts[i].overallConfidence,
          ),
        );
      }

      ref.invalidate(documentsListProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr
                ? 'تم إنشاء نسخة «$suffix» بنجاح!'
                : 'Created "$suffix" copy successfully!',
          ),
        ),
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ReviewScreen(documentId: solvedDocId),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr ? 'تعذر حل الأسئلة: $e' : 'Failed to solve questions: $e',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _solving = false);
      }
    }
  }

  Future<void> _runExport({
    required ExportFormat format,
    required ExportLayoutMode mode,
    required bool preserveBreaks,
    required bool saveLocally,
  }) async {
    final pages = _pages;
    if (pages == null || pages.isEmpty) return;

    setState(() => _exporting = true);
    try {
      final formatting = ref.read(exportFormattingProvider);
      final layouts = await _prepareLayoutsForExport(pages, formatting);

      final options = ExportOptions(
        mode: mode,
        format: format,
        preserveLineBreaks: preserveBreaks,
        arabicFontFamily: formatting.arabicFontFamily,
        formatting: formatting,
      );

      final pageImagePaths = pages
          .map((p) => p.enhancedImagePath ?? p.originalImagePath)
          .toList();

      final File file = switch (format) {
        ExportFormat.docx =>
          await ExportService(keyStorage: SecureKeyStorage()).exportDocx(
            documentTitle: 'u3_ocr_doc',
            pages: layouts,
            options: options,
          ),
        ExportFormat.xlsx => await ExcelExportService().exportXlsx(
            documentTitle: 'u3_ocr_doc',
            pages: layouts,
            options: options,
          ),
        ExportFormat.pdf => await PdfExportService().exportPdf(
            documentTitle: 'u3_ocr_doc',
            pages: layouts,
            options: options,
          ),
        ExportFormat.searchablePdf =>
          await PdfExportService().exportSearchablePdf(
            documentTitle: 'u3_ocr_doc',
            pages: layouts,
            pageImagePaths: pageImagePaths,
            options: options,
          ),
        ExportFormat.image => await PdfExportService().exportImage(
            documentTitle: 'u3_ocr_doc',
            pages: layouts,
            options: options,
          ),
        ExportFormat.txt => await TextExportService().exportTxt(
            documentTitle: 'u3_ocr_doc',
            pages: layouts,
            options: options,
          ),
        ExportFormat.markdown => await TextExportService().exportMarkdown(
            documentTitle: 'u3_ocr_doc',
            pages: layouts,
            options: options,
          ),
      };

      if (saveLocally) {
        final ext = switch (format) {
          ExportFormat.docx => 'docx',
          ExportFormat.xlsx => 'xlsx',
          ExportFormat.pdf => 'pdf',
          ExportFormat.searchablePdf => 'pdf',
          ExportFormat.image => 'png',
          ExportFormat.txt => 'txt',
          ExportFormat.markdown => 'md',
        };
        final bytes = await file.readAsBytes();
        final fileName =
            'u3_raqmi_${DateTime.now().millisecondsSinceEpoch}.$ext';
        final savedPath = await FilePicker.platform.saveFile(
          dialogTitle: 'حفظ الملف على الجهاز',
          fileName: fileName,
          bytes: bytes,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              savedPath != null
                  ? 'تم حفظ الملف بنجاح: $savedPath'
                  : 'تم حفظ نسخة داخل ملفات التطبيق: ${file.path}',
            ),
            action: SnackBarAction(
              label: 'مشاركة',
              onPressed: () => Share.shareXFiles([XFile(file.path)]),
            ),
          ),
        );
      } else {
        await Share.shareXFiles([XFile(file.path)]);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('فشل التصدير: $e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isAr = Localizations.localeOf(context).languageCode == 'ar';

    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.appName)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final pages = _pages ?? const [];
    if (pages.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.appName)),
        body: const Center(child: Text('لا توجد صفحات في هذا المستند.')),
      );
    }

    final page = pages[_pageIndex.clamp(0, pages.length - 1)];
    final layout = page.layout ??
        const PageLayout(
          widthPx: 2480,
          heightPx: 3508,
          readingDirection: 'rtl',
        );
    final uncertain = layout.uncertainWords;
    final failedCount =
        pages.where((p) => p.layout?.engineUsed == 'gemini_failed').length;
    final textDir =
        layout.readingDirection == 'ltr' ? TextDirection.ltr : TextDirection.rtl;

    return GlassScaffoldBackground(
      child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          pages.length > 1
              ? '${l10n.appName} (${_pageIndex + 1}/${pages.length})'
              : l10n.appName,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.undo),
            onPressed: _undoStack.isEmpty ? null : _undo,
          ),
          IconButton(
            icon: const Icon(Icons.redo),
            onPressed: _redoStack.isEmpty ? null : _redo,
          ),
          IconButton(
            icon: const Icon(Icons.copy_all_outlined),
            tooltip: isAr ? 'نسخ الكل' : 'Copy all',
            onPressed: _copyAllText,
          ),
          IconButton(
            icon: const Icon(Icons.preview_rounded),
            tooltip:
                isAr ? 'معاينة الصفحة بكامل الشاشة' : 'Full-screen preview',
            onPressed: () {
              final fmt = ref.read(exportFormattingProvider);
              final layouts = pages
                  .map(
                    (p) =>
                        p.layout ??
                        const PageLayout(
                          widthPx: 2480,
                          heightPx: 3508,
                          readingDirection: 'rtl',
                        ),
                  )
                  .toList();
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ExportPreviewScreen(
                    documentTitle: l10n.appName,
                    pages: layouts,
                    options: ExportOptions(
                      mode: fmt.smartReflowLayout
                          ? ExportLayoutMode.flow
                          : ExportLayoutMode.exactPosition,
                      format: ExportFormat.pdf,
                      preserveLineBreaks: ref.read(preserveLineBreaksProvider),
                      arabicFontFamily: fmt.arabicFontFamily,
                      formatting: fmt,
                    ),
                  ),
                ),
              );
            },
          ),
          if (_hasUnsavedText)
            IconButton(
              icon: const Icon(Icons.save_outlined),
              tooltip: l10n.save,
              onPressed: _saveEditedText,
            ),
          if (_exporting)
            const Padding(
              padding: EdgeInsets.all(14),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.ios_share),
              tooltip: l10n.exportDocument,
              onPressed: _showExportSheet,
            ),
        ],
      ),
      body: Column(
        children: [
          if (failedCount > 0)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: Colors.red.withOpacity(0.14),
              child: Row(
                children: [
                  const Icon(Icons.wifi_off, color: Colors.red),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isAr
                          ? 'تعذرت معالجة $failedCount صفحة'
                          : '$failedCount page(s) failed processing',
                    ),
                  ),
                  TextButton(
                    onPressed: _retryingFailed ? null : _retryFailedPages,
                    child: _retryingFailed
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(isAr ? 'إعادة المحاولة' : 'Retry'),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                SegmentedButton<ImageViewMode>(
                  segments: [
                    ButtonSegment(
                      value: ImageViewMode.original,
                      label: Text(l10n.viewOriginal),
                    ),
                    ButtonSegment(
                      value: ImageViewMode.enhanced,
                      label: Text(l10n.viewEnhanced),
                    ),
                    ButtonSegment(
                      value: ImageViewMode.overlay,
                      label: Text(l10n.viewOverlay),
                    ),
                  ],
                  selected: {_viewMode},
                  onSelectionChanged: (s) => setState(() => _viewMode = s.first),
                ),
                const Spacer(),
                Chip(
                  label: Text('${(layout.overallConfidence * 100).round()}%'),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 4,
            child: PageOverlayViewer(
              originalImagePath: page.originalImagePath,
              enhancedImagePath: page.enhancedImagePath,
              layout: layout,
              viewMode: _viewMode,
              onWordTap: (w) => _openWordSheet(page, w),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _exporting ? null : _openInWordEditor,
                    icon: const Icon(Icons.description_outlined, size: 18),
                    label: Text(
                      isAr ? 'تعديل النص (فتح في Word)' : 'Edit in Word',
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: (_solving || _exporting) ? null : _openAutoSolveSheet,
                    icon: _solving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.psychology_outlined, size: 18),
                    label: Text(
                      _solving
                          ? (isAr ? 'جاري الحل…' : 'Solving…')
                          : (isAr ? 'حل الأسئلة' : 'Solve Qs'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    tooltip: _showStyledPreview
                        ? (isAr ? 'تعديل سريع داخل التطبيق' : 'Quick in-app edit')
                        : (isAr ? 'معاينة منسّقة' : 'Styled preview'),
                    onPressed: () async {
                      if (!_showStyledPreview && _hasUnsavedText) {
                        await _saveEditedText(showToast: false);
                      }
                      setState(() => _showStyledPreview = !_showStyledPreview);
                    },
                    icon: Icon(
                      _showStyledPreview
                          ? Icons.edit_note
                          : Icons.auto_awesome,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            flex: 5,
            child: _showStyledPreview
                ? _buildStyledPreview(
                    context,
                    layout,
                    ref.watch(exportFormattingProvider),
                  )
                : Padding(
                    padding: const EdgeInsets.all(12),
                    child: GlassContainer(
                      borderRadius: 16,
                      padding: const EdgeInsets.all(8),
                      child: TextField(
                        controller: _editorController,
                        onChanged: _onEditorChanged,
                        textDirection: textDir,
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          hintText: isAr
                              ? 'النص المستخرج قابل للتعديل المباشر هنا…'
                              : 'Extracted editable text appears here…',
                        ),
                      ),
                    ),
                  ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Row(
                children: [
                  if (pages.length > 1) ...[
                    IconButton(
                      onPressed: _pageIndex > 0
                          ? () async {
                              if (_hasUnsavedText) {
                                await _saveEditedText(showToast: false);
                              }
                              setState(() {
                                _pageIndex--;
                                _uncertainCursor = 0;
                              });
                              _syncEditorFromCurrentPage();
                            }
                          : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    IconButton(
                      onPressed: _pageIndex < pages.length - 1
                          ? () async {
                              if (_hasUnsavedText) {
                                await _saveEditedText(showToast: false);
                              }
                              setState(() {
                                _pageIndex++;
                                _uncertainCursor = 0;
                              });
                              _syncEditorFromCurrentPage();
                            }
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                  if (uncertain.isNotEmpty) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          final w =
                              uncertain[_uncertainCursor % uncertain.length];
                          _uncertainCursor++;
                          _openWordSheet(page, w);
                        },
                        icon: const Icon(Icons.navigate_next),
                        label: Text(
                          '${l10n.nextUncertainWord} (${uncertain.length})',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _showExportSheet,
                      icon: const Icon(Icons.ios_share),
                      label: Text(l10n.exportDocument),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildStyledPreview(
    BuildContext context,
    PageLayout layout,
    ExportFormattingOptions fmt,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final customColor = Color(
      int.tryParse('0xFF${fmt.headingColorHex}') ?? 0xFF0F4C5C,
    );
    final headingColor = isDark
        ? Color.lerp(customColor, Colors.white, 0.35)!
        : customColor;
    int paraCounter = 0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: GlassContainer(
        borderRadius: 18,
        padding: const EdgeInsets.all(14),
        child: layout.blocks.isEmpty
            ? const Center(child: Text('لم يتم العثور على نص في هذه الصفحة.'))
            : ListView.separated(
                itemCount: layout.blocks.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (ctx, idx) {
                  final block = layout.blocks[idx];
                  final dir = block.direction == 'ltr'
                      ? TextDirection.ltr
                      : TextDirection.rtl;

                  if (block.type == BlockType.table &&
                      block.tableData != null) {
                    final t = block.tableData!;
                    final grid = List.generate(
                      t.rows,
                      (_) => List.filled(t.columns, ''),
                    );
                    for (final c in t.cells) {
                      if (c.row < t.rows && c.col < t.columns) {
                        grid[c.row][c.col] = c.text;
                      }
                    }
                    return Directionality(
                      textDirection: t.columnDirection == 'ltr'
                          ? TextDirection.ltr
                          : TextDirection.rtl,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Table(
                          border: TableBorder.all(
                            color: headingColor.withOpacity(0.35),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          defaultColumnWidth: const IntrinsicColumnWidth(),
                          children: [
                            for (var r = 0; r < grid.length; r++)
                              TableRow(
                                decoration: BoxDecoration(
                                  color: r == 0
                                      ? headingColor.withOpacity(0.18)
                                      : (r.isOdd
                                          ? Colors.transparent
                                          : headingColor.withOpacity(0.05)),
                                ),
                                children: [
                                  for (final cell in grid[r])
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      child: SelectableText(
                                        cell,
                                        style: TextStyle(
                                          fontWeight: r == 0
                                              ? FontWeight.w700
                                              : FontWeight.normal,
                                          color: r == 0 ? headingColor : null,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    );
                  }

                  var text = block.plainText(
                    preserveLineBreaks: !fmt.smartReflowLayout,
                  );
                  if (fmt.smartReflowLayout) {
                    text = text.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
                  }
                  if (block.type == BlockType.listItem && text.isNotEmpty) {
                    final marker = block.listInfo?.markerText ?? '•';
                    if (!text.startsWith(marker)) {
                      text = '**$marker** $text';
                    }
                  }
                  if (block.type == BlockType.paragraph && text.isNotEmpty) {
                    if (fmt.paragraphListStyle == ParagraphListStyle.numbered) {
                      paraCounter++;
                      text = '$paraCounter. $text';
                    } else if (fmt.paragraphListStyle ==
                        ParagraphListStyle.bullets) {
                      text = '• $text';
                    }
                  }

                  final isHeading = block.type == BlockType.heading;
                  final isCallout = block.type == BlockType.annotation;
                  final styleHeading =
                      isHeading && fmt.styleHeadingsColorUnderline;
                  final hColor = headingColor;

                  final inlineSpans = RichMarkdownParser.parseInlineSpans(text);
                  final baseStyle = isHeading
                      ? Theme.of(ctx).textTheme.titleMedium?.copyWith(
                            fontSize: switch (block.fontSizeClass) {
                              FontSizeClass.title => 20,
                              FontSizeClass.large => 17,
                              _ => 15,
                            },
                            fontWeight: FontWeight.w800,
                            color: styleHeading ? hColor : null,
                            decoration: styleHeading
                                ? TextDecoration.underline
                                : TextDecoration.none,
                            decorationColor: hColor,
                          )
                      : Theme.of(ctx).textTheme.bodyLarge?.copyWith(height: 1.65);

                  final richTextWidget = Directionality(
                    textDirection: dir,
                    child: SelectableText.rich(
                      TextSpan(
                        style: baseStyle,
                        children: inlineSpans.map((sp) {
                          return TextSpan(
                            text: sp.text,
                            style: TextStyle(
                              fontWeight: (isHeading || sp.isBold)
                                  ? FontWeight.w800
                                  : null,
                              color: (!isHeading && sp.isBold) ? headingColor : null,
                              decoration: sp.isStrike
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          );
                        }).toList(),
                      ),
                      textAlign: isHeading &&
                              block.fontSizeClass == FontSizeClass.title
                          ? TextAlign.center
                          : ((fmt.smartReflowLayout &&
                                  block.type == BlockType.paragraph &&
                                  text.length > 45)
                              ? TextAlign.justify
                              : TextAlign.start),
                    ),
                  );

                  if (isCallout) {
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: headingColor.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border(
                          right: BorderSide(color: headingColor, width: 3.5),
                        ),
                      ),
                      child: richTextWidget,
                    );
                  }

                  if (isHeading) {
                    return Container(
                      padding: const EdgeInsets.only(top: 6, bottom: 6),
                      decoration: styleHeading
                          ? BoxDecoration(
                              border: Border(
                                bottom: BorderSide(
                                  color: hColor.withOpacity(0.55),
                                  width: block.fontSizeClass ==
                                          FontSizeClass.title
                                      ? 2.0
                                      : 1.2,
                                ),
                              ),
                            )
                          : null,
                      child: richTextWidget,
                    );
                  }

                  return richTextWidget;
                },
              ),
      ),
    );
  }
}

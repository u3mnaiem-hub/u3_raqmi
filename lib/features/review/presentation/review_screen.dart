import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../../core/security/secure_key_storage.dart';
import '../../../l10n/app_localizations.dart';
import '../../documents/domain/models/document_models.dart';
import '../../documents/domain/models/layout_models.dart';
import '../../documents/presentation/document_providers.dart';
import '../../export/data/export_service.dart';
import '../../export/data/pdf_export_service.dart';
import '../../export/domain/export_options.dart';
import '../../settings/presentation/settings_screen.dart';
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

  @override
  void initState() {
    super.initState();
    _loadPages();
  }

  Future<void> _loadPages() async {
    final db = ref.read(appDatabaseProvider);
    final loaded = await db.getPagesForDocument(widget.documentId);
    if (!mounted) return;
    setState(() {
      _pages = loaded;
      _loading = false;
    });
  }

  Future<void> _openWordSheet(DocumentPageRecord page, OcrWord word) async {
    final db = ref.read(appDatabaseProvider);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => WordCorrectionSheet(
        word: word,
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
    final pages = _pages;
    if (pages == null || pages.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    final preserveBreaks = ref.read(preserveLineBreaksProvider);

    ExportLayoutMode selectedMode = ExportLayoutMode.flow;

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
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
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _runExport(
                      format: ExportFormat.docx,
                      mode: selectedMode,
                      preserveBreaks: preserveBreaks,
                    );
                  },
                  icon: const Icon(Icons.description_outlined),
                  label: Text(l10n.exportDocx),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _runExport(
                      format: ExportFormat.pdf,
                      mode: selectedMode,
                      preserveBreaks: preserveBreaks,
                    );
                  },
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: Text(l10n.exportPdf),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _runExport({
    required ExportFormat format,
    required ExportLayoutMode mode,
    required bool preserveBreaks,
  }) async {
    final pages = _pages;
    if (pages == null || pages.isEmpty) return;

    setState(() => _exporting = true);
    try {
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
      final options = ExportOptions(
        mode: mode,
        format: format,
        preserveLineBreaks: preserveBreaks,
      );

      final file = format == ExportFormat.docx
          ? await ExportService(keyStorage: SecureKeyStorage()).exportDocx(
              documentTitle: 'u3_raqmi_doc',
              pages: layouts,
              options: options,
            )
          : await PdfExportService().exportPdf(
              documentTitle: 'u3_raqmi_doc',
              pages: layouts,
              options: options,
            );

      await Share.shareXFiles([XFile(file.path)]);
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
    final isOffline = layout.engineUsed == 'tesseract_offline';

    return Scaffold(
      appBar: AppBar(
        title: Text(
          pages.length > 1
              ? '${l10n.appName} (${_pageIndex + 1}/${pages.length})'
              : l10n.appName,
        ),
        actions: [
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
          if (isOffline)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: Colors.amber.withOpacity(0.22),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: Colors.orange),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.offlineTesseractWarning,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
            flex: 5,
            child: PageOverlayViewer(
              originalImagePath: page.originalImagePath,
              enhancedImagePath: page.enhancedImagePath,
              layout: layout,
              viewMode: _viewMode,
              onWordTap: (w) => _openWordSheet(page, w),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            flex: 4,
            child: layout.blocks.isEmpty
                ? const Center(child: Text('لم يتم العثور على نص في هذه الصفحة.'))
                : ListView.builder(
                    padding: const EdgeInsets.all(14),
                    itemCount: layout.blocks.length,
                    itemBuilder: (context, idx) {
                      final block = layout.blocks[idx];
                      final isRtl = block.direction == 'rtl';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Directionality(
                          textDirection:
                              isRtl ? TextDirection.rtl : TextDirection.ltr,
                          child: SelectableText(
                            block.plainText(),
                            style: Theme.of(context).textTheme.bodyLarge,
                          ),
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  if (pages.length > 1) ...[
                    IconButton(
                      onPressed: _pageIndex > 0
                          ? () => setState(() {
                                _pageIndex--;
                                _uncertainCursor = 0;
                              })
                          : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    IconButton(
                      onPressed: _pageIndex < pages.length - 1
                          ? () => setState(() {
                                _pageIndex++;
                                _uncertainCursor = 0;
                              })
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                  if (uncertain.isNotEmpty)
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          final w = uncertain[_uncertainCursor % uncertain.length];
                          _uncertainCursor++;
                          _openWordSheet(page, w);
                        },
                        icon: const Icon(Icons.navigate_next),
                        label: Text(
                          '${l10n.nextUncertainWord} (${uncertain.length})',
                        ),
                      ),
                    )
                  else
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
    );
  }
}

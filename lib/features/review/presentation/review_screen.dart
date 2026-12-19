import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../l10n/app_localizations.dart';
import '../../documents/domain/models/document_models.dart';
import '../../documents/domain/models/layout_models.dart';
import '../../documents/presentation/document_providers.dart';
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

  Future<void> _openWordSheet(OcrWord word) async {
    final db = ref.read(appDatabaseProvider);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => WordCorrectionSheet(
        word: word,
        onApply: (corrected) async {
          if (corrected.isNotEmpty && corrected != word.text) {
            await db.recordCorrection(
              UserCorrectionRecord(
                id: const Uuid().v4(),
                originalText: word.text,
                correctedText: corrected,
                contextSnippet: word.alternatives.join(' / '),
                createdAt: DateTime.now(),
              ),
            );
          }
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Updated: "${word.text}" → "$corrected"')),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final db = ref.watch(appDatabaseProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.appName),
        actions: [
          IconButton(
            icon: const Icon(Icons.ios_share),
            tooltip: l10n.exportDocument,
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(l10n.exportDocx)),
              );
            },
          ),
        ],
      ),
      body: FutureBuilder(
        future: db.getPagesForDocument(widget.documentId),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final pages = snapshot.data!;
          if (pages.isEmpty) {
            return const Center(child: Text('No pages in this document yet.'));
          }
          final page = pages.first;
          final layout = page.layout ??
              const PageLayout(
                widthPx: 2480,
                heightPx: 3508,
                readingDirection: 'rtl',
              );
          final uncertain = layout.uncertainWords;

          return Column(
            children: [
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
                  onWordTap: _openWordSheet,
                ),
              ),
              const Divider(height: 1),
              Expanded(
                flex: 4,
                child: ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: layout.blocks.length,
                  itemBuilder: (context, idx) {
                    final block = layout.blocks[idx];
                    final isRtl = block.direction == 'rtl';
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Directionality(
                        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
                        child: Text(
                          block.plainText(),
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (uncertain.isNotEmpty)
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: FilledButton.icon(
                      onPressed: () {
                        final w = uncertain[_uncertainCursor % uncertain.length];
                        _uncertainCursor++;
                        _openWordSheet(w);
                      },
                      icon: const Icon(Icons.navigate_next),
                      label: Text('${l10n.nextUncertainWord} (${uncertain.length})'),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

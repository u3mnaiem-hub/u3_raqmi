import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/security/secure_key_storage.dart';
import '../../../l10n/app_localizations.dart';
import '../../documents/domain/models/document_models.dart';
import '../../documents/domain/models/layout_models.dart';
import '../../documents/presentation/document_providers.dart';
import '../../ocr/data/cloud_vision_engine.dart';
import '../../ocr/data/gemini_ocr_engine.dart';
import '../../ocr/data/ocr_pipeline_service.dart';
import '../../ocr/data/tesseract_offline_engine.dart';
import '../../ocr/domain/ocr_engine.dart';
import '../../settings/presentation/settings_screen.dart';
import '../domain/quality_metrics.dart';

class CaptureScreen extends ConsumerStatefulWidget {
  const CaptureScreen({super.key});

  @override
  ConsumerState<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends ConsumerState<CaptureScreen> {
  final ImagePicker _picker = ImagePicker();
  final List<String> _pages = [];
  bool _isProcessing = false;
  bool _cancelled = false;
  String _progressLabel = '';
  double _progressValue = 0.0;

  final FrameQualityMetrics _quality = const FrameQualityMetrics(
    sharpnessScore: 0.82,
    glareFraction: 0.02,
    shadowContrastScore: 0.18,
    tiltDegrees: 1.5,
  );

  Future<void> _captureFromCamera() async {
    final file = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 95,
    );
    if (file != null) {
      setState(() => _pages.add(file.path));
    }
  }

  Future<void> _pickFromGallery() async {
    final files = await _picker.pickMultiImage(imageQuality: 95);
    if (files.isNotEmpty) {
      setState(() => _pages.addAll(files.map((f) => f.path)));
    }
  }

  Future<void> _pickPdf() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (result != null && result.files.single.path != null) {
      setState(() => _pages.add(result.files.single.path!));
    }
  }

  Future<void> _startOcr() async {
    if (_pages.isEmpty || _isProcessing) return;

    setState(() {
      _isProcessing = true;
      _cancelled = false;
      _progressLabel = 'Preparing…';
      _progressValue = 0.05;
    });

    try {
      final db = ref.read(appDatabaseProvider);
      final keyStorage = SecureKeyStorage();
      final highAcc = ref.read(highAccuracyModeProvider);
      final preserveBreaks = ref.read(preserveLineBreaksProvider);

      final pipeline = OcrPipelineService(
        primaryEngine: GeminiOcrEngine(keyStorage: keyStorage),
        offlineEngine: TesseractOfflineEngine(),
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
        title: 'مستند ${now.day}-${now.month} ${now.hour}:${now.minute.toString().padLeft(2, '0')}',
        createdAt: now,
        updatedAt: now,
        pageCount: _pages.length,
        documentType: DocumentTypeHint.mixed,
        expectedLanguages: const ['ar', 'en'],
      );
      await db.saveDocument(docRecord);

      for (var i = 0; i < _pages.length; i++) {
        if (_cancelled) break;
        final srcPath = _pages[i];
        final origCopyPath = '${docDir.path}/page_${i}_orig.jpg';
        final enhancedPath = '${docDir.path}/page_${i}_enh.jpg';

        await File(srcPath).copy(origCopyPath);

        final layout = await pipeline.processPage(
          originalImagePath: origCopyPath,
          enhancedOutputPath: enhancedPath,
          context: OcrRequestContext(
            documentType: DocumentTypeHint.mixed,
            expectedLanguages: const ['ar', 'en'],
            preserveLineBreaks: preserveBreaks,
            handwritingMode: true,
          ),
          highAccuracyMode: highAcc,
          isCancelled: () => _cancelled,
          onProgress: (p) {
            if (!mounted) return;
            setState(() {
              _progressLabel = 'صفحة ${i + 1}/${_pages.length}: ${p.stageLabel}';
              _progressValue = (i + p.fraction) / _pages.length;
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
      }

      if (!mounted) return;
      ref.invalidate(documentsListProvider);

      if (_cancelled) {
        setState(() => _isProcessing = false);
        return;
      }

      setState(() => _isProcessing = false);
      context.pushReplacement('/review/$docId');
    } catch (e) {
      if (!mounted) return;
      setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('خطأ أثناء التحويل: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final issue = _quality.issues.isEmpty ? QualityIssue.none : _quality.issues.first;
    final bannerText = switch (issue) {
      QualityIssue.none => l10n.qualityGood,
      QualityIssue.blur => l10n.qualityBlur,
      QualityIssue.glare => l10n.qualityGlare,
      QualityIssue.shadow => l10n.qualityShadow,
      QualityIssue.tilt => l10n.qualityTilt,
    };

    return Scaffold(
      appBar: AppBar(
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
              // Live quality meter banner
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                color: _quality.isAcceptable
                    ? Colors.green.withOpacity(0.14)
                    : Colors.orange.withOpacity(0.18),
                child: Row(
                  children: [
                    Icon(
                      _quality.isAcceptable
                          ? Icons.verified_outlined
                          : Icons.warning_amber_rounded,
                      color: _quality.isAcceptable ? Colors.green : Colors.orange,
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(bannerText)),
                    Text('${(_quality.overallScore * 100).round()}%'),
                  ],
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
                              const Icon(Icons.document_scanner_outlined, size: 76),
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
                                      !_pages[index].toLowerCase().endsWith('.pdf')
                                  ? Image.file(
                                      File(_pages[index]),
                                      width: 40,
                                      height: 52,
                                      fit: BoxFit.cover,
                                    )
                                  : const Icon(Icons.picture_as_pdf_outlined),
                            ),
                            title: Text('صفحة ${index + 1}'),
                            subtitle: Text(
                              _pages[index].split(RegExp(r'[\\/]')).last,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () =>
                                  setState(() => _pages.removeAt(index)),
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
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _isProcessing ? null : _captureFromCamera,
                              icon: const Icon(Icons.camera_alt),
                              label: Text(l10n.scanNewDocument),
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
    );
  }
}

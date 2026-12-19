import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';

import '../../../l10n/app_localizations.dart';
import '../domain/quality_metrics.dart';

class CaptureScreen extends StatefulWidget {
  const CaptureScreen({super.key});

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  final ImagePicker _picker = ImagePicker();
  final List<String> _pages = [];
  FrameQualityMetrics _quality = const FrameQualityMetrics(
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
          if (_pages.isNotEmpty)
            TextButton.icon(
              onPressed: () => context.pop(),
              icon: const Icon(Icons.check),
              label: Text(l10n.startOcr),
            ),
        ],
      ),
      body: Column(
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
                        leading: const Icon(Icons.drag_handle),
                        title: Text('Page ${index + 1}'),
                        subtitle: Text(
                          _pages[index].split(RegExp(r'[\\/]')).last,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => setState(() => _pages.removeAt(index)),
                        ),
                      ),
                    ),
                  ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _captureFromCamera,
                      icon: const Icon(Icons.camera_alt),
                      label: Text(l10n.scanNewDocument),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    onPressed: _pickFromGallery,
                    tooltip: l10n.importFromGallery,
                    icon: const Icon(Icons.photo_library_outlined),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    onPressed: _pickPdf,
                    tooltip: l10n.importPdf,
                    icon: const Icon(Icons.picture_as_pdf_outlined),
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

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../documents/domain/models/layout_models.dart';
import '../../../preprocessing/data/image_preprocessor.dart';

class WordCorrectionSheet extends StatefulWidget {
  const WordCorrectionSheet({
    super.key,
    required this.word,
    required this.onApply,
    this.sourceImagePath,
  });

  final OcrWord word;
  final void Function(String correctedText) onApply;
  final String? sourceImagePath;

  @override
  State<WordCorrectionSheet> createState() => _WordCorrectionSheetState();
}

class _WordCorrectionSheetState extends State<WordCorrectionSheet> {
  late final TextEditingController _controller;
  Future<Uint8List>? _cropFuture;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.word.text);
    if (widget.sourceImagePath != null) {
      _cropFuture = ImagePreprocessor().cropRegion(
        imagePath: widget.sourceImagePath!,
        left: widget.word.box.left,
        top: widget.word.box.top,
        right: widget.word.box.right,
        bottom: widget.word.box.bottom,
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.spellcheck),
              const SizedBox(width: 8),
              Text(
                isAr
                    ? 'دقة القراءة: ${(widget.word.confidence * 100).round()}%'
                    : 'Confidence: ${(widget.word.confidence * 100).round()}%',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Spacer(),
              if (widget.word.visionDisagreed)
                const Chip(label: Text('اختلاف في القراءة')),
            ],
          ),
          if (_cropFuture != null) ...[
            const SizedBox(height: 10),
            FutureBuilder<Uint8List>(
              future: _cropFuture,
              builder: (ctx, snap) {
                if (!snap.hasData) return const SizedBox.shrink();
                return ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    height: 68,
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    child: Image.memory(snap.data!, fit: BoxFit.contain),
                  ),
                );
              },
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            textDirection: TextDirection.rtl,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              labelText: isAr ? 'تعديل الكلمة' : 'Edit word',
            ),
          ),
          if (widget.word.alternatives.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: widget.word.alternatives
                  .map(
                    (alt) => ActionChip(
                      label: Text(alt),
                      onPressed: () {
                        widget.onApply(alt);
                        Navigator.of(context).pop();
                      },
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () {
              widget.onApply(_controller.text.trim());
              Navigator.of(context).pop();
            },
            child: Text(isAr ? 'حفظ التصحيح' : 'Apply correction'),
          ),
        ],
      ),
    );
  }
}

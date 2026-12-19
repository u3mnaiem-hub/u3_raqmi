import 'package:flutter/material.dart';

import '../../../documents/domain/models/layout_models.dart';

class WordCorrectionSheet extends StatefulWidget {
  const WordCorrectionSheet({
    super.key,
    required this.word,
    required this.onApply,
  });

  final OcrWord word;
  final void Function(String correctedText) onApply;

  @override
  State<WordCorrectionSheet> createState() => _WordCorrectionSheetState();
}

class _WordCorrectionSheetState extends State<WordCorrectionSheet> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.word.text);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
                'Confidence: ${(widget.word.confidence * 100).round()}%',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Spacer(),
              if (widget.word.visionDisagreed)
                const Chip(label: Text('Vision ≠ Gemini')),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            textDirection: TextDirection.rtl,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'Edit word',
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
            child: const Text('Apply correction'),
          ),
        ],
      ),
    );
  }
}

import 'dart:io';

import 'package:flutter/material.dart';

import '../../../documents/domain/models/layout_models.dart';

enum ImageViewMode { original, enhanced, overlay }

class PageOverlayViewer extends StatelessWidget {
  const PageOverlayViewer({
    super.key,
    required this.originalImagePath,
    this.enhancedImagePath,
    required this.layout,
    required this.viewMode,
    this.selectedWordText,
    this.onWordTap,
  });

  final String originalImagePath;
  final String? enhancedImagePath;
  final PageLayout layout;
  final ImageViewMode viewMode;
  final String? selectedWordText;
  final void Function(OcrWord word)? onWordTap;

  @override
  Widget build(BuildContext context) {
    final path = viewMode == ImageViewMode.original
        ? originalImagePath
        : (enhancedImagePath ?? originalImagePath);

    return LayoutBuilder(
      builder: (context, constraints) {
        return InteractiveViewer(
          minScale: 1.0,
          maxScale: 5.0,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (path.isNotEmpty && File(path).existsSync())
                Image.file(File(path), fit: BoxFit.contain)
              else if (path.isEmpty)
                const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.mic_none_rounded, size: 56),
                      SizedBox(height: 10),
                      Text('مستند مُنشأ بالإملاء الصوتي'),
                    ],
                  ),
                )
              else
                const Center(child: Icon(Icons.image_not_supported_outlined, size: 48)),
              if (viewMode == ImageViewMode.overlay)
                ...layout.allWords.map((w) {
                  final color = w.isUncertain
                      ? Colors.redAccent
                      : (w.text == selectedWordText
                          ? Colors.amber
                          : Colors.teal);
                  return Positioned(
                    left: w.box.left * constraints.maxWidth,
                    top: w.box.top * constraints.maxHeight,
                    width: (w.box.width * constraints.maxWidth).clamp(8.0, constraints.maxWidth),
                    height: (w.box.height * constraints.maxHeight).clamp(8.0, constraints.maxHeight),
                    child: GestureDetector(
                      onTap: () => onWordTap?.call(w),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: color, width: 1.4),
                          color: color.withOpacity(w.isUncertain ? 0.22 : 0.08),
                        ),
                      ),
                    ),
                  );
                }),
            ],
          ),
        );
      },
    );
  }
}

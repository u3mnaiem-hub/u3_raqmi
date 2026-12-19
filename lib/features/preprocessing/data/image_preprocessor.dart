import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../../../core/constants/app_constants.dart';
import '../../../core/utils/hash_utils.dart';

class ImageTile {
  const ImageTile({
    required this.index,
    required this.bytes,
    required this.topFraction,
    required this.bottomFraction,
  });

  final int index;
  final Uint8List bytes;
  final double topFraction;
  final double bottomFraction;
}

class PreparedImageResult {
  const PreparedImageResult({
    required this.enhancedBytes,
    required this.enhancedPath,
    required this.imageHash,
    required this.widthPx,
    required this.heightPx,
    required this.rotationAppliedDeg,
    required this.regionQualityScore,
    required this.tiles,
  });

  final Uint8List enhancedBytes;
  final String enhancedPath;
  final String imageHash;
  final int widthPx;
  final int heightPx;
  final int rotationAppliedDeg;
  final double regionQualityScore;
  final List<ImageTile> tiles;
}

/// Image preparation pipeline designed specifically for Arabic handwriting accuracy.
///
/// Key rule (Section 3):
/// NEVER hard-binarize or aggressively threshold the image sent to AI OCR models.
/// Thin strokes and Arabic dots (nuqat) disappear under binarization.
/// Binarization is strictly isolated in [prepareForTesseractFallback].
class ImagePreprocessor {
  /// Runs image enhancement inside a background isolate to keep UI smooth.
  Future<PreparedImageResult> prepareForAiOcr({
    required String originalPath,
    required String outputPath,
    bool forceGrayscale = false,
  }) async {
    final originalBytes = await File(originalPath).readAsBytes();
    final result = await compute(
      _enhanceIsolate,
      _EnhanceRequest(
        bytes: originalBytes,
        forceGrayscale: forceGrayscale,
      ),
    );

    await File(outputPath).writeAsBytes(result.enhancedBytes, flush: true);

    return PreparedImageResult(
      enhancedBytes: result.enhancedBytes,
      enhancedPath: outputPath,
      imageHash: result.imageHash,
      widthPx: result.widthPx,
      heightPx: result.heightPx,
      rotationAppliedDeg: result.rotationAppliedDeg,
      regionQualityScore: result.regionQualityScore,
      tiles: result.tiles,
    );
  }

  /// Softly crops a single word/region from the original image for review zoom
  /// or single-region re-OCR.
  Future<Uint8List> cropRegion({
    required String imagePath,
    required double left,
    required double top,
    required double right,
    required double bottom,
    double paddingFraction = 0.08,
  }) async {
    final bytes = await File(imagePath).readAsBytes();
    return compute(
      _cropIsolate,
      _CropRequest(
        bytes: bytes,
        left: left,
        top: top,
        right: right,
        bottom: bottom,
        paddingFraction: paddingFraction,
      ),
    );
  }

  /// Strictly for offline Tesseract fallback ONLY — never used for Gemini/Vision.
  Future<Uint8List> prepareForTesseractFallback(Uint8List colorBytes) async {
    return compute(_binarizeForTesseractIsolate, colorBytes);
  }
}

class _EnhanceRequest {
  const _EnhanceRequest({required this.bytes, required this.forceGrayscale});
  final Uint8List bytes;
  final bool forceGrayscale;
}

class _EnhancePayload {
  const _EnhancePayload({
    required this.enhancedBytes,
    required this.imageHash,
    required this.widthPx,
    required this.heightPx,
    required this.rotationAppliedDeg,
    required this.regionQualityScore,
    required this.tiles,
  });

  final Uint8List enhancedBytes;
  final String imageHash;
  final int widthPx;
  final int heightPx;
  final int rotationAppliedDeg;
  final double regionQualityScore;
  final List<ImageTile> tiles;
}

_EnhancePayload _enhanceIsolate(_EnhanceRequest req) {
  var decoded = img.decodeImage(req.bytes);
  if (decoded == null) {
    throw StateError('Failed to decode captured image.');
  }

  // 1. Respect EXIF orientation.
  decoded = img.bakeOrientation(decoded);

  // 2. Keep long edge within 2400..3200px to preserve Arabic dots (nuqat).
  final longEdge = math.max(decoded.width, decoded.height);
  if (longEdge > AppConstants.maxLongEdgePx) {
    final scale = AppConstants.maxLongEdgePx / longEdge;
    decoded = img.copyResize(
      decoded,
      width: (decoded.width * scale).round(),
      height: (decoded.height * scale).round(),
      interpolation: img.Interpolation.cubic,
    );
  }

  // 3. Gentle contrast normalization (NO hard binarization).
  var enhanced = img.adjustColor(
    decoded,
    contrast: 1.12,
    brightness: 1.03,
    saturation: req.forceGrayscale ? 0.0 : 0.96,
  );

  // 4. Mild edge-preserving smoothing to reduce sensor noise without erasing dots.
  enhanced = img.gaussianBlur(enhanced, radius: 1);
  // Subtle unsharp recovery via contrast bump.
  enhanced = img.adjustColor(enhanced, contrast: 1.04);

  final qualityScore = _estimateSharpnessProxy(enhanced);

  // 5. Encode high-quality JPEG (92) to preserve ink details.
  final enhancedBytes = Uint8List.fromList(
    img.encodeJpg(enhanced, quality: AppConstants.enhancedJpegQuality),
  );
  final imageHash = HashUtils.sha256Hex(enhancedBytes);

  // 6. Split into overlapping horizontal tiles if image is very large/dense.
  final tiles = <ImageTile>[];
  final pixelCount = enhanced.width * enhanced.height;
  if (pixelCount >= AppConstants.tileTriggerPixelCount) {
    const tileCount = 3;
    final overlap = AppConstants.tileOverlapFraction;
    final step = (1.0 - overlap) / tileCount;
    for (var i = 0; i < tileCount; i++) {
      final topFrac = (i * step).clamp(0.0, 1.0);
      final bottomFrac = (topFrac + step + overlap).clamp(0.0, 1.0);
      final y = (topFrac * enhanced.height).round();
      final h = ((bottomFrac - topFrac) * enhanced.height).round().clamp(1, enhanced.height - y);
      final cropped = img.copyCrop(
        enhanced,
        x: 0,
        y: y,
        width: enhanced.width,
        height: h,
      );
      tiles.add(
        ImageTile(
          index: i,
          bytes: Uint8List.fromList(
            img.encodeJpg(cropped, quality: AppConstants.enhancedJpegQuality),
          ),
          topFraction: topFrac,
          bottomFraction: bottomFrac,
        ),
      );
    }
  }

  return _EnhancePayload(
    enhancedBytes: enhancedBytes,
    imageHash: imageHash,
    widthPx: enhanced.width,
    heightPx: enhanced.height,
    rotationAppliedDeg: 0,
    regionQualityScore: qualityScore,
    tiles: tiles,
  );
}

double _estimateSharpnessProxy(img.Image image) {
  final step = math.max(2, (math.min(image.width, image.height) / 160).round());
  double diffSum = 0;
  int count = 0;
  for (int y = step; y < image.height - step; y += step) {
    for (int x = step; x < image.width - step; x += step) {
      final c = img.getLuminance(image.getPixel(x, y));
      final r = img.getLuminance(image.getPixel(x + step, y));
      final b = img.getLuminance(image.getPixel(x, y + step));
      diffSum += (c - r).abs() + (c - b).abs();
      count++;
    }
  }
  if (count == 0) return 0.5;
  final avg = diffSum / count;
  return (avg / 45.0).clamp(0.0, 1.0);
}

class _CropRequest {
  const _CropRequest({
    required this.bytes,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.paddingFraction,
  });

  final Uint8List bytes;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final double paddingFraction;
}

Uint8List _cropIsolate(_CropRequest req) {
  final decoded = img.decodeImage(req.bytes);
  if (decoded == null) return req.bytes;

  final padX = (req.right - req.left) * req.paddingFraction;
  final padY = (req.bottom - req.top) * req.paddingFraction;
  final x0 = ((req.left - padX).clamp(0.0, 1.0) * decoded.width).round();
  final y0 = ((req.top - padY).clamp(0.0, 1.0) * decoded.height).round();
  final x1 = ((req.right + padX).clamp(0.0, 1.0) * decoded.width).round();
  final y1 = ((req.bottom + padY).clamp(0.0, 1.0) * decoded.height).round();

  final cropped = img.copyCrop(
    decoded,
    x: x0,
    y: y0,
    width: math.max(1, x1 - x0),
    height: math.max(1, y1 - y0),
  );
  return Uint8List.fromList(img.encodePng(cropped));
}

Uint8List _binarizeForTesseractIsolate(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return bytes;
  final gray = img.grayscale(decoded);
  final bw = img.luminanceThreshold(gray, threshold: 0.58);
  return Uint8List.fromList(img.encodePng(bw));
}

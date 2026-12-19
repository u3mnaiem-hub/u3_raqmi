import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../../core/constants/app_constants.dart';
import '../../../core/security/secure_key_storage.dart';
import '../../../core/utils/box_converter.dart';
import '../../documents/domain/models/layout_models.dart';

class CloudVisionWord {
  const CloudVisionWord({
    required this.text,
    required this.box,
    required this.confidence,
  });

  final String text;
  final NormalizedBox box;
  final double confidence;
}

class CloudVisionResult {
  const CloudVisionResult({
    required this.fullText,
    required this.lineCount,
    required this.words,
  });

  final String fullText;
  final int lineCount;
  final List<CloudVisionWord> words;
}

/// Secondary/verifier engine calling Google Cloud Vision DOCUMENT_TEXT_DETECTION
/// via Firebase Cloud Functions proxy for Pass 3 cross-checking.
class CloudVisionVerifier {
  CloudVisionVerifier({
    required this.keyStorage,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final SecureKeyStorage keyStorage;
  final http.Client _client;

  Future<CloudVisionResult> verify(Uint8List imageBytes) async {
    final baseUrl =
        await keyStorage.readBackendUrl() ?? AppConstants.defaultBackendBaseUrl;
    final byoKey = await keyStorage.readVisionApiKey();

    final response = await _client
        .post(
          Uri.parse('$baseUrl/visionVerify'),
          headers: {
            'Content-Type': 'application/json',
            if (byoKey != null && byoKey.isNotEmpty) 'X-Vision-Api-Key': byoKey,
          },
          body: jsonEncode({
            'imageBase64': base64Encode(imageBytes),
          }),
        )
        .timeout(AppConstants.ocrRequestTimeout);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Vision verify failed: HTTP ${response.statusCode}');
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final rawWords = (data['words'] as List?) ?? const [];
    return CloudVisionResult(
      fullText: (data['fullText'] as String?) ?? '',
      lineCount: (data['lineCount'] as int?) ?? 0,
      words: rawWords
          .map(
            (e) => CloudVisionWord(
              text: (e['text'] as String?) ?? '',
              box: NormalizedBox.fromJson(e['box'] as Map<String, dynamic>),
              confidence: (e['confidence'] as num?)?.toDouble() ?? 0.5,
            ),
          )
          .toList(),
    );
  }

  /// Aligns Cloud Vision words with Gemini layout by bounding-box IoU.
  /// Whenever the two engines disagree, the word is flagged as uncertain and
  /// BOTH readings are preserved as alternatives. Never silently replaces!
  PageLayout crossCheck(PageLayout geminiLayout, CloudVisionResult vision) {
    final updatedBlocks = geminiLayout.blocks.map((block) {
      final updatedLines = block.lines.map((line) {
        final updatedWords = line.words.map((word) {
          CloudVisionWord? bestMatch;
          double bestIou = 0.0;
          for (final vw in vision.words) {
            final iou = word.box.iou(vw.box);
            if (iou > bestIou) {
              bestIou = iou;
              bestMatch = vw;
            }
          }
          if (bestMatch == null || bestIou < 0.20) return word;

          if (_clean(bestMatch.text) == _clean(word.text)) {
            return word;
          }

          final alts = <String>{...word.alternatives, bestMatch.text}
              .where((a) => a.isNotEmpty && a != word.text)
              .take(3)
              .toList();

          final flags = word.flags.contains(WordFlag.uncertain)
              ? word.flags
              : [...word.flags, WordFlag.uncertain];

          return word.copyWith(
            alternatives: alts,
            flags: flags,
            visionDisagreed: true,
          );
        }).toList();
        return line.copyWith(words: updatedWords);
      }).toList();
      return block.copyWith(lines: updatedLines);
    }).toList();

    return PageLayout(
      widthPx: geminiLayout.widthPx,
      heightPx: geminiLayout.heightPx,
      physicalWidthMm: geminiLayout.physicalWidthMm,
      physicalHeightMm: geminiLayout.physicalHeightMm,
      orientationDegrees: geminiLayout.orientationDegrees,
      readingDirection: geminiLayout.readingDirection,
      margins: geminiLayout.margins,
      columnsCount: geminiLayout.columnsCount,
      hasRuledLines: geminiLayout.hasRuledLines,
      hasGrid: geminiLayout.hasGrid,
      blocks: updatedBlocks,
      overallConfidence: geminiLayout.overallConfidence,
      engineUsed: '${geminiLayout.engineUsed}+vision',
    );
  }

  String _clean(String s) =>
      s.replaceAll(RegExp(r'[\u064B-\u0652\u0640\s]'), '').trim();
}

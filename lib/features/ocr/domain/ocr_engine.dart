import 'dart:typed_data';

import '../../documents/domain/models/layout_models.dart';

class OcrRequestContext {
  const OcrRequestContext({
    required this.documentType,
    required this.expectedLanguages,
    this.personalDictionaryTerms = const [],
    this.preserveLineBreaks = true,
    this.handwritingMode = true,
    this.allowHeadingRewrite = true,
    this.regionHint,
  });

  final DocumentTypeHint documentType;
  final List<String> expectedLanguages;
  final List<String> personalDictionaryTerms;
  final bool preserveLineBreaks;
  final bool handwritingMode;
  final bool allowHeadingRewrite;
  final String? regionHint;
}

class OcrEngineResult {
  const OcrEngineResult({
    required this.layout,
    required this.engineName,
    this.isLowAccuracyOffline = false,
    this.warnings = const [],
  });

  final PageLayout layout;
  final String engineName;
  final bool isLowAccuracyOffline;
  final List<String> warnings;
}

/// Swappable OCR engine interface (Section 4).
abstract class OcrEngine {
  String get engineId;
  bool get isOfflineFallback => false;

  Future<OcrEngineResult> runPass1({
    required Uint8List imageBytes,
    required OcrRequestContext context,
  });

  Future<OcrEngineResult> runPass2Verify({
    required Uint8List imageBytes,
    required PageLayout pass1Layout,
    required OcrRequestContext context,
  });
}

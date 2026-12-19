import 'layout_models.dart';

class DocumentPageRecord {
  const DocumentPageRecord({
    required this.id,
    required this.documentId,
    required this.pageIndex,
    required this.originalImagePath,
    this.enhancedImagePath,
    this.enhancedImageHash,
    this.layout,
    this.overallConfidence = 0.0,
  });

  final String id;
  final String documentId;
  final int pageIndex;
  final String originalImagePath;
  final String? enhancedImagePath;
  final String? enhancedImageHash;
  final PageLayout? layout;
  final double overallConfidence;
}

class DocumentRecord {
  const DocumentRecord({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.pageCount = 0,
    this.thumbnailPath,
    this.documentType = DocumentTypeHint.mixed,
    this.expectedLanguages = const ['ar', 'en'],
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int pageCount;
  final String? thumbnailPath;
  final DocumentTypeHint documentType;
  final List<String> expectedLanguages;
}

class UserCorrectionRecord {
  const UserCorrectionRecord({
    required this.id,
    required this.originalText,
    required this.correctedText,
    required this.contextSnippet,
    required this.createdAt,
  });

  final String id;
  final String originalText;
  final String correctedText;
  final String contextSnippet;
  final DateTime createdAt;
}

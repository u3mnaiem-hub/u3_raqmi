import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:u3_raqmi/features/curriculum/data/curriculum_library_store.dart';
import 'package:u3_raqmi/features/ocr/data/gemini_ocr_engine.dart';

void main() {
  group('Gemini Files API caching & large PDF limits', () {
    test('CurriculumLibraryStore limits allow 35 MB grade PDFs and batches', () {
      const gradePdfBytes = 35 * 1024 * 1024;
      expect(CurriculumLibraryStore.maxSingleFileBytes, greaterThanOrEqualTo(gradePdfBytes));
      expect(CurriculumLibraryStore.maxSingleFileBytes, 100 * 1024 * 1024);
      expect(CurriculumLibraryStore.maxTotalBatchBytes, 200 * 1024 * 1024);
      expect(CurriculumLibraryStore.inlineThresholdBytes, 10 * 1024 * 1024);
    });

    test('CurriculumItem serializes and validates 48h Gemini fileUri cache', () {
      final now = DateTime.utc(2026, 12, 28, 12, 0);
      final validExp = now.add(const Duration(hours: 47));
      final item = CurriculumItem(
        id: 'grade_5',
        title: 'منهج الصف الخامس.pdf',
        category: 'الصف الخامس',
        filePath: '/tmp/grade5.pdf',
        sizeBytes: 35 * 1024 * 1024,
        addedAt: now,
        geminiFileUri: 'https://generativelanguage.googleapis.com/v1beta/files/abc123',
        geminiFileExpiresAt: validExp,
      );

      final roundTrip = CurriculumItem.fromJson(item.toJson());
      expect(roundTrip.geminiFileUri, item.geminiFileUri);
      expect(roundTrip.hasValidGeminiFileUri(now), isTrue);

      // Within 5-minute safety buffer -> treated as expired so it refreshes cleanly
      final soonExp = roundTrip.copyWith(
        geminiFileExpiresAt: now.add(const Duration(minutes: 4)),
      );
      expect(soonExp.hasValidGeminiFileUri(now), isFalse);

      // Cleared cache -> invalid
      final cleared = roundTrip.copyWith(clearGeminiFileCache: true);
      expect(cleared.hasValidGeminiFileUri(now), isFalse);
    });

    test('GeminiPdfInput.hasValidCachedUri respects expiry buffer', () {
      final now = DateTime.utc(2026, 12, 28, 12, 0);
      final valid = GeminiPdfInput(
        displayName: 'grade6.pdf',
        bytes: Uint8List(0),
        cachedFileUri: 'https://generativelanguage.googleapis.com/v1beta/files/xyz',
        cachedExpiresAt: now.add(const Duration(hours: 12)),
      );
      expect(valid.hasValidCachedUri(now), isTrue);

      final expired = GeminiPdfInput(
        displayName: 'grade6.pdf',
        bytes: Uint8List(0),
        cachedFileUri: 'https://generativelanguage.googleapis.com/v1beta/files/xyz',
        cachedExpiresAt: now.subtract(const Duration(minutes: 1)),
      );
      expect(expired.hasValidCachedUri(now), isFalse);
    });
  });
}

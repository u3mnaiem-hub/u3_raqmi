import 'package:flutter_test/flutter_test.dart';
import 'package:u3_raqmi/core/utils/arabic_normalizer.dart';

void main() {
  group('ArabicNormalizer', () {
    test('strips tashkeel and tatweel cleanly', () {
      expect(
        ArabicNormalizer.normalizeForSearch('بِسْمِ اللّٰـهِ الرَّحْمٰنِ'),
        'بسم الله الرحمن',
      );
    });

    test('unifies alef, yaa/alef maqsura, taa marbuta, and Arabic-Indic digits', () {
      expect(
        ArabicNormalizer.containsArabicAware(
          'إقرار استلام رقم ١٢٣٤ من مدرسة المصطفى',
          'اقرار استلام رقم 1234 من مدرسه المصطفي',
        ),
        isTrue,
      );
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:u3_raqmi/core/utils/bidi_utils.dart';

void main() {
  group('BidiUtils', () {
    test('infers RTL for Arabic text and LTR for English text', () {
      expect(BidiUtils.inferDirection('بسم الله الرحمن الرحيم'), 'rtl');
      expect(BidiUtils.inferDirection('Invoice #1042'), 'ltr');
    });

    test('splits mixed Arabic and English line into ordered script runs', () {
      final runs = BidiUtils.splitByScript('تم فتح ملف PDF اليوم');
      expect(runs.length, greaterThanOrEqualTo(3));
      expect(runs.any((r) => r.isArabic && r.text.contains('تم')), isTrue);
      expect(runs.any((r) => !r.isArabic && r.text.contains('PDF')), isTrue);
      expect(runs.any((r) => r.isArabic && r.text.contains('اليوم')), isTrue);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:u3_raqmi/features/ocr/data/gemini_ocr_engine.dart';

void main() {
  group('Comprehensive Question Bank generator', () {
    test('parseCurriculumUnits parses clean and fenced JSON safely', () {
      const raw = '''
```json
[
  {"unit": "الوحدة الأولى: المادة", "lessons": ["الدرس الأول: الحالات", "الدرس الثاني: التغيرات"]},
  {"title": "الوحدة الثانية: الطاقة", "lessons": ["الدرس الأول: الصور"]},
  {"unit": "", "lessons": ["تجاهل"]}
]
```
''';
      final units = GeminiOcrEngine.parseCurriculumUnits(raw);
      expect(units.length, 2);
      expect(units[0].title, 'الوحدة الأولى: المادة');
      expect(units[0].lessons, ['الدرس الأول: الحالات', 'الدرس الثاني: التغيرات']);
      expect(units[1].title, 'الوحدة الثانية: الطاقة');
      expect(units[1].lessons, ['الدرس الأول: الصور']);
    });

    test('parseCurriculumUnits returns empty list for invalid responses', () {
      expect(GeminiOcrEngine.parseCurriculumUnits('لا توجد وحدات'), isEmpty);
      expect(GeminiOcrEngine.parseCurriculumUnits('[{invalid}]'), isEmpty);
    });

    test('buildSyllabusExtractionPrompt covers entire PDF and extra filter', () {
      final prompt = GeminiOcrEngine.buildSyllabusExtractionPrompt(
        fileNames: const ['علوم الصف الخامس.pdf'],
        extraInstructions: 'الوحدة الثانية فقط',
      );

      expect(prompt, contains('first page to the very last page'));
      expect(prompt, contains('علوم الصف الخامس.pdf'));
      expect(prompt, contains('الوحدة الثانية فقط'));
      expect(prompt, contains('"lessons"'));
    });

    test('buildUnitQuestionBankPrompt demands full lesson coverage & answer key', () {
      const unit = CurriculumUnit(
        title: 'الخلية والحياة',
        lessons: ['مكونات الخلية', 'الأنشطة الخلوية'],
      );
      final prompt = GeminiOcrEngine.buildUnitQuestionBankPrompt(
        unit: unit,
        unitIndex: 1,
        totalUnits: 3,
        expectedLanguages: const ['ar', 'en'],
        extraInstructions: 'ركّز على الرسوم والتعاريف',
      );

      expect(prompt, contains('الوحدة 1 من 3: الخلية والحياة'));
      expect(prompt, contains('- مكونات الخلية'));
      expect(prompt, contains('- الأنشطة الخلوية'));
      expect(prompt, contains('at least 6–8 questions per lesson'));
      expect(prompt, contains('at least 5–6 questions per lesson'));
      expect(prompt, contains('[[PAGE_BREAK]]'));
      expect(prompt, contains('# نموذج إجابة — الخلية والحياة'));
      expect(prompt, contains('ركّز على الرسوم والتعاريف'));
    });

    test('buildComprehensiveQuestionBankFallbackPrompt demands all units', () {
      final prompt = GeminiOcrEngine.buildComprehensiveQuestionBankFallbackPrompt(
        fileNames: const ['term1.pdf'],
        expectedLanguages: const ['en'],
      );

      expect(prompt, contains('FIRST page to the LAST page'));
      expect(prompt, contains('English'));
      expect(prompt, contains('[[PAGE_BREAK]]'));
    });
  });
}

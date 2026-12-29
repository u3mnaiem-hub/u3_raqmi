import 'dart:math' as math;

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

    test('parseCurriculumQuestions parses structured JSON and normalizes types', () {
      const raw = '''
```json
[
  {
    "type": "اختيار من متعدد",
    "lesson": "الدرس الأول",
    "question": "ما وحدة قياس الكتلة؟",
    "options": ["أ) المتر", "ب) الكيلوجرام", "ج) الثانية", "د) اللتر"],
    "answer": "ب) الكيلوجرام"
  },
  {
    "type": "tf",
    "unit": "الوحدة الثانية",
    "question": "الشمس كوكب.",
    "answer": "خطأ — الشمس نجم."
  },
  {
    "type": "أكمل",
    "question": "يدور القمر حول ______.",
    "answer": "الأرض"
  }
]
```
''';
      final qs = GeminiOcrEngine.parseCurriculumQuestions(
        raw,
        fallbackUnit: 'الوحدة الأولى',
      );
      expect(qs.length, 3);
      expect(qs[0].type, 'mcq');
      expect(qs[0].unit, 'الوحدة الأولى');
      expect(qs[0].options.length, 4);
      expect(qs[1].type, 'tf');
      expect(qs[1].unit, 'الوحدة الثانية');
      expect(qs[2].type, 'complete');
    });

    test('formatQuestionBankMarkdown shuffles across units with unified Answer Key & missed warning', () {
      const questions = [
        CurriculumQuestion(
          type: 'mcq',
          unit: 'الوحدة 1',
          lesson: 'درس 1',
          question: 'سؤال وحدة 1 أ',
          options: ['أ) 1', 'ب) 2', 'ج) 3', 'د) 4'],
          answer: 'أ) 1',
        ),
        CurriculumQuestion(
          type: 'mcq',
          unit: 'الوحدة 2',
          lesson: 'درس 1',
          question: 'سؤال وحدة 2 أ',
          options: ['أ) س', 'ب) ص', 'ج) ع', 'د) م'],
          answer: 'ب) ص',
        ),
        CurriculumQuestion(
          type: 'mcq',
          unit: 'الوحدة 3',
          lesson: 'درس 1',
          question: 'سؤال وحدة 3 أ',
          options: ['أ) أ', 'ب) ب', 'ج) ج', 'د) د'],
          answer: 'ج) ج',
        ),
        CurriculumQuestion(
          type: 'tf',
          unit: 'الوحدة 1',
          lesson: 'درس 2',
          question: 'عبارة صح أو خطأ',
          answer: 'صح',
        ),
      ];

      final md = GeminiOcrEngine.formatQuestionBankMarkdown(
        questions: questions,
        expectedLanguages: const ['ar'],
        shuffleAcrossCurriculum: true,
        missedUnits: const ['الوحدة 4'],
        random: math.Random(42),
      );

      expect(md, contains('> **إجمالي الأسئلة:** 4 سؤالاً'));
      expect(md, contains('**الوحدات المغطاة:** 3'));
      expect(md, contains('**التوزيع:** اختيار من متعدد (3)'));
      expect(md, contains('عشوائي شامل لكامل المنهج'));
      expect(md, contains('## أولاً: اختر الإجابة الصحيحة (3)'));
      expect(md, contains('## ثانياً: ضع علامة (✓) أو (✗) أمام العبارات التالية (1)'));
      expect(md, contains('- **أ)** 1'));
      expect(md, contains('(        )'));
      expect(md, contains('> **تنبيه:**'));
      expect(md, contains('الوحدة 4'));
      expect(md, contains('[[PAGE_BREAK]]'));
      expect(md, contains('# نموذج الإجابة النموذجي الموحّد'));
      expect(md, contains('| رقم | النوع | الإجابة النموذجية | الوحدة |'));
    });

    test('formatQuestionBankMarkdown groups by unit when shuffle is disabled', () {
      const questions = [
        CurriculumQuestion(
          type: 'mcq',
          unit: 'الوحدة الأولى',
          lesson: 'درس 1',
          question: 'س1',
          options: ['أ) 1', 'ب) 2'],
          answer: 'أ) 1',
        ),
        CurriculumQuestion(
          type: 'tf',
          unit: 'الوحدة الثانية',
          lesson: 'درس 1',
          question: 'س2',
          answer: 'صح',
        ),
      ];

      final md = GeminiOcrEngine.formatQuestionBankMarkdown(
        questions: questions,
        expectedLanguages: const ['ar'],
        shuffleAcrossCurriculum: false,
      );

      expect(md, contains('## الوحدة الأولى (1)'));
      expect(md, contains('## الوحدة الثانية (1)'));
      expect(md, contains('مرتب حسب الوحدات'));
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
  });
}

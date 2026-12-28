import 'package:flutter_test/flutter_test.dart';
import 'package:u3_raqmi/features/ocr/data/gemini_ocr_engine.dart';

void main() {
  group('GeminiOcrEngine.buildAutoSolvePrompt', () {
    test('inline mode places Arabic answer under each question without refs', () {
      final prompt = GeminiOcrEngine.buildAutoSolvePrompt(
        documentText: '1. ما هي عاصمة مصر؟\n2. احسب 5 × 6.',
        mode: AutoSolveMode.inline,
        expectedLanguages: const ['ar'],
      );

      expect(prompt, contains('Output layout mode: INLINE'));
      expect(prompt, contains('**الإجابة:**'));
      expect(prompt, contains('No reference curriculum PDF is attached.'));
      expect(prompt, contains('ملاحظة: الإجابات مقترحة بالذكاء الاصطناعي'));
      expect(prompt, contains('1. ما هي عاصمة مصر؟'));
      expect(prompt.contains('[[PAGE_BREAK]]'), isFalse);
    });

    test('answerKey mode outputs questions first then concise answer key table', () {
      final prompt = GeminiOcrEngine.buildAutoSolvePrompt(
        documentText: '1. 2 + 2 = ؟\n2. صح أم خطأ: الشمس نجم.',
        mode: AutoSolveMode.answerKey,
        expectedLanguages: const ['ar', 'en'],
      );

      expect(prompt, contains('Output layout mode: ANSWER KEY AT THE END'));
      expect(prompt, contains('[[PAGE_BREAK]]'));
      expect(prompt, contains('# نموذج الإجابة'));
      expect(prompt, contains('| رقم السؤال | الإجابة |'));
    });

    test('includes attached curriculum PDF reference names and extra instructions', () {
      final prompt = GeminiOcrEngine.buildAutoSolvePrompt(
        documentText: '1. عرّف التمثيل الضوئي.',
        mode: AutoSolveMode.inline,
        expectedLanguages: const ['ar'],
        referenceFileNames: const ['علوم الصف الخامس - الوحدة الأولى.pdf'],
        extraInstructions: 'التزم بالتعريف الحرفي من الكتاب.',
      );

      expect(prompt, contains('Reference curriculum PDF file(s) attached:'));
      expect(prompt, contains('علوم الصف الخامس - الوحدة الأولى.pdf'));
      expect(prompt, contains('التزم بالتعريف الحرفي من الكتاب.'));
    });

    test('uses English labels when expectedLanguages is en only', () {
      final prompt = GeminiOcrEngine.buildAutoSolvePrompt(
        documentText: '1. What is 3 + 4?',
        mode: AutoSolveMode.answerKey,
        expectedLanguages: const ['en'],
      );

      expect(prompt, contains('# Answer Key'));
      expect(prompt, contains('| Question # | Answer |'));
      expect(prompt, contains('Note: Answers are AI-generated suggestions'));
    });
  });
}

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../../core/constants/app_constants.dart';
import '../../../core/errors/failures.dart';
import '../../../core/security/secure_key_storage.dart';
import '../../../core/utils/rich_markdown_parser.dart';
import '../../documents/domain/models/layout_models.dart';
import '../domain/ocr_engine.dart';
import '../domain/ocr_prompts.dart';

/// Output layout mode for automatically solving worksheet/booklet questions.
enum AutoSolveMode {
  /// Places the answer directly underneath each question.
  inline,

  /// Keeps all questions untouched first, then starts a concise answer key page.
  answerKey,
}

/// Metadata returned by Gemini Files API after uploading a large PDF.
class GeminiUploadedFile {
  const GeminiUploadedFile({
    required this.fileUri,
    required this.fileName,
    required this.expiresAt,
  });

  final String fileUri;
  final String fileName;
  final DateTime expiresAt;
}

/// Reference PDF input supporting either inline bytes (small files) or cached
/// Gemini Files API URIs (large files such as 35 MB curriculum PDFs).
class GeminiPdfInput {
  const GeminiPdfInput({
    required this.displayName,
    required this.bytes,
    this.cachedFileUri,
    this.cachedExpiresAt,
    this.onUploaded,
  });

  final String displayName;
  final Uint8List bytes;
  final String? cachedFileUri;
  final DateTime? cachedExpiresAt;
  final Future<void> Function(GeminiUploadedFile uploaded)? onUploaded;

  bool hasValidCachedUri([DateTime? now]) {
    final uri = cachedFileUri?.trim() ?? '';
    final exp = cachedExpiresAt;
    if (uri.isEmpty || exp == null) return false;
    final refNow = now ?? DateTime.now().toUtc();
    return exp.toUtc().isAfter(refNow.add(const Duration(minutes: 5)));
  }
}

/// Represents a single unit/chapter and its lessons discovered during full-syllabus scanning.
class CurriculumUnit {
  const CurriculumUnit({
    required this.title,
    this.lessons = const [],
  });

  final String title;
  final List<String> lessons;
}

/// Structured question item returned per unit so Dart can genuinely shuffle
/// questions across ALL units/lessons and build one unified Answer Key table.
class CurriculumQuestion {
  const CurriculumQuestion({
    required this.type,
    required this.unit,
    required this.lesson,
    required this.question,
    required this.answer,
    this.options = const [],
  });

  /// Normalized type key: `'mcq'`, `'tf'`, `'complete'`, or `'essay'`.
  final String type;
  final String unit;
  final String lesson;
  final String question;
  final String answer;
  final List<String> options;
}

/// Primary OCR engine calling our Firebase Cloud Functions proxy (preferred)
/// or optionally using a user-supplied BYO Gemini key from secure storage.
class GeminiOcrEngine implements OcrEngine {
  GeminiOcrEngine({
    required this.keyStorage,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final SecureKeyStorage keyStorage;
  final http.Client _client;

  @override
  String get engineId => 'gemini';

  @override
  bool get isOfflineFallback => false;

  Future<String?> _effectiveGeminiKey() async {
    final stored = await keyStorage.readGeminiApiKey();
    if (stored != null && stored.trim().isNotEmpty) return stored.trim();
    if (AppConstants.defaultGeminiApiKey.trim().isNotEmpty) {
      return AppConstants.defaultGeminiApiKey.trim();
    }
    return null;
  }

  bool _isRealBackendUrl(String url) {
    final trimmed = url.trim();
    return (trimmed.startsWith('https://') || trimmed.startsWith('http://')) &&
        !trimmed.contains('YOUR_PROJECT_ID');
  }

  /// Returns true ONLY when the user or deployment actually configured either
  /// a real Firebase backend URL or a Gemini API key. Prevents wasting time
  /// calling a placeholder/empty URL when running in zero-setup offline mode!
  Future<bool> isConfigured() async {
    final storedUrl = await keyStorage.readBackendUrl();
    final baseUrl = (storedUrl == null || storedUrl.trim().isEmpty)
        ? AppConstants.defaultBackendBaseUrl
        : storedUrl.trim();
    final hasCustomBackend = _isRealBackendUrl(baseUrl);
    final key = await _effectiveGeminiKey();
    return hasCustomBackend || (key != null && key.isNotEmpty);
  }

  /// Sends an entire PDF directly to Gemini (`mime_type: application/pdf`) in
  /// ONE single API call using Rich Structured Markdown — matches Gemini App's
  /// exact accuracy & rich colored formatting with ZERO JSON truncation crashes!
  Future<List<PageLayout>> runNativePdfOcr({
    required Uint8List pdfBytes,
    required OcrRequestContext context,
    int? expectedPageCount,
  }) async {
    final apiKey = await _effectiveGeminiKey();
    if (apiKey == null || apiKey.isEmpty) {
      throw const AppFailure('No Gemini API key configured.', code: 'no_key');
    }
    final modelId =
        await keyStorage.readGeminiModel() ?? AppConstants.defaultGeminiModel;
    final prompt = OcrPrompts.buildRichMarkdownPdfPrompt(
      context,
      expectedPageCount: expectedPageCount,
    );

    final rawMarkdown = await _callGeminiText(
      apiKey: apiKey,
      modelId: modelId,
      mimeType: 'application/pdf',
      dataBytes: pdfBytes,
      prompt: prompt,
      timeout: const Duration(seconds: 150),
    );

    final pages = RichMarkdownParser.parseMultiPage(
      rawMarkdown,
      engineUsed: 'gemini-rich-pdf',
    );
    if (pages.isEmpty) {
      throw const AppFailure('Gemini PDF returned empty content.', code: 'empty_pages');
    }
    return pages;
  }

  /// Transcribes recorded or imported audio into clean, punctuated, structured
  /// Rich Markdown pages ready to review and export to Word/PDF.
  Future<List<PageLayout>> runAudioDictation({
    required Uint8List audioBytes,
    required String mimeType,
    required OcrRequestContext context,
  }) async {
    final apiKey = await _effectiveGeminiKey();
    if (apiKey == null || apiKey.isEmpty) {
      throw const AppFailure('No Gemini API key configured.', code: 'no_key');
    }
    final modelId =
        await keyStorage.readGeminiModel() ?? AppConstants.defaultGeminiModel;

    final langHint = context.expectedLanguages.length == 1
        ? (context.expectedLanguages.first == 'ar'
            ? 'Arabic only (keep English proper nouns if spoken)'
            : 'English only')
        : 'Arabic and English (preserve each spoken language naturally)';

    final prompt = '''
You are an expert professional transcriptionist and document editor.
Transcribe the attached audio recording faithfully in: $langHint.

Formatting rules:
- Produce clean, well-punctuated text organized into readable paragraphs.
- Remove filler sounds (uh, um, اممم، يعني غير المقصودة) gently without losing any meaning, names, numbers, dates, or legal/technical terms.
- Use Rich Markdown hierarchy where natural:
  - `# Title` only if the speaker announces a document title.
  - `## Section Heading` for clear new sections/topics.
  - `- item` or `1. item` for spoken bullet points or numbered lists.
  - `**key phrase**` sparingly for explicitly emphasized terms.
  - Insert `[[PAGE_BREAK]]` only if the speaker explicitly says "صفحة جديدة" or "new page".
- Do NOT add commentary, introductions, or notes about the audio. Return ONLY the formatted document content.
''';

    final rawMarkdown = await _callGeminiText(
      apiKey: apiKey,
      modelId: modelId,
      mimeType: mimeType,
      dataBytes: audioBytes,
      prompt: prompt,
      timeout: const Duration(seconds: 150),
    );

    final pages = RichMarkdownParser.parseMultiPage(
      rawMarkdown,
      engineUsed: 'gemini-voice',
    );
    if (pages.isEmpty) {
      throw const AppFailure(
        'Gemini returned empty transcription.',
        code: 'empty_pages',
      );
    }
    return pages;
  }

  /// Processes one or more curriculum PDF files together with a user prompt
  /// (question bank, summary, or custom task) and returns formatted pages.
  /// Large PDFs (e.g. 35 MB per grade) are automatically uploaded via Gemini
  /// Files API and reused for up to 48 hours via [GeminiPdfInput.cachedFileUri].
  Future<List<PageLayout>> runMultiPdfTask({
    List<Uint8List> pdfBytesList = const [],
    List<String> fileNames = const [],
    List<GeminiPdfInput>? pdfInputs,
    required String taskPrompt,
    required List<String> expectedLanguages,
    void Function(String statusLabel)? onStatus,
  }) async {
    final apiKey = await _effectiveGeminiKey();
    if (apiKey == null || apiKey.isEmpty) {
      throw const AppFailure(
        'مفتاح خدمة التحويل غير مفعّل — يرجى إضافته من الإعدادات أولاً.',
        code: 'no_key',
      );
    }

    final inputs = pdfInputs ??
        [
          for (var i = 0; i < pdfBytesList.length; i++)
            GeminiPdfInput(
              displayName: i < fileNames.length ? fileNames[i] : 'ref_$i.pdf',
              bytes: pdfBytesList[i],
            ),
        ];

    if (inputs.isEmpty) {
      throw const AppFailure(
        'يرجى اختيار ملف واحد على الأقل.',
        code: 'empty_files',
      );
    }
    final totalBytes =
        inputs.fold<int>(0, (sum, item) => sum + item.bytes.length);
    if (totalBytes > 200 * 1024 * 1024) {
      throw const AppFailure(
        'الحجم الإجمالي للملفات المحددة يتجاوز الحد المسموح (200 ميجابايت). يرجى اختيار ملفات أقل.',
        code: 'size_limit',
      );
    }

    final modelId =
        await keyStorage.readGeminiModel() ?? AppConstants.defaultGeminiModel;

    final langHint = expectedLanguages.length == 1
        ? (expectedLanguages.first == 'ar' ? 'Arabic' : 'English')
        : 'Arabic (preserving English terms where used in the source)';

    final namesList = inputs.map((e) => e.displayName).join(' | ');
    final prompt = '''
You are an expert educator and curriculum assistant.
Use ONLY the attached PDF reference file(s): $namesList.
Respond in: $langHint.

Task requested by the user:
$taskPrompt

Formatting rules:
- Return clean, ready-to-export Rich Markdown:
  - `# Main Title`
  - `## Section Heading`
  - `- bullet` or `1. numbered item`
  - `**bold**` for labels, answers, and key terms
  - Markdown tables where helpful (e.g., comparison or answer key)
  - Use `[[PAGE_BREAK]]` between major parts (e.g., before the answer key).
- Do NOT invent facts outside the attached PDFs. Return ONLY the document content with no meta commentary.
''';

    final pdfParts = await _buildPdfParts(
      apiKey: apiKey,
      inputs: inputs,
      onStatus: onStatus,
    );
    final parts = <Map<String, dynamic>>[
      {'text': prompt},
      ...pdfParts,
    ];

    onStatus?.call('تحليل الملفات وإعداد المحتوى…');
    final rawMarkdown = await _callGeminiPartsText(
      apiKey: apiKey,
      modelId: modelId,
      parts: parts,
      timeout: const Duration(seconds: 210),
    );

    final pages = RichMarkdownParser.parseMultiPage(
      rawMarkdown,
      engineUsed: 'curriculum-ai',
    );
    if (pages.isEmpty) {
      throw const AppFailure(
        'لم يتم إرجاع أي محتوى من الملفات المحددة.',
        code: 'empty_pages',
      );
    }
    return pages;
  }

  /// Parses the JSON array of units & lessons returned by syllabus scanning.
  /// Tolerates Markdown code fences and skips empty/malformed entries safely.
  static List<CurriculumUnit> parseCurriculumUnits(String rawText) {
    var cleaned = rawText.trim();
    if (cleaned.startsWith('```')) {
      cleaned = cleaned
          .replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '')
          .replaceFirst(RegExp(r'\s*```$'), '')
          .trim();
    }
    final startIdx = cleaned.indexOf('[');
    final endIdx = cleaned.lastIndexOf(']');
    if (startIdx == -1 || endIdx <= startIdx) return const [];

    try {
      final decoded = jsonDecode(cleaned.substring(startIdx, endIdx + 1));
      if (decoded is! List) return const [];
      final units = <CurriculumUnit>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final title = (item['unit'] ?? item['title'] ?? '').toString().trim();
        if (title.isEmpty) continue;
        final rawLessons = item['lessons'];
        final lessons = rawLessons is List
            ? rawLessons
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .toList()
            : const <String>[];
        units.add(CurriculumUnit(title: title, lessons: lessons));
      }
      return units;
    } catch (_) {
      return const [];
    }
  }

  /// Step 1 prompt: scans the entire attached PDF(s) from first page to last page
  /// and extracts every unit/chapter and all lessons as strict JSON.
  static String buildSyllabusExtractionPrompt({
    required List<String> fileNames,
    String extraInstructions = '',
  }) {
    final trimmedExtra = extraInstructions.trim();
    final filterBlock = trimmedExtra.isEmpty
        ? ''
        : '\nUser scope/filter instructions (respect if a specific unit or range is requested):\n$trimmedExtra\n';

    return '''
You are a curriculum analyzer.
Inspect the ENTIRE attached PDF file(s) from the very first page to the very last page: ${fileNames.join(' | ')}.
List ALL units, chapters, or major themes in order, and inside each unit list ALL of its lessons/topics.
Do NOT skip later units or summarize only the table of contents if additional chapters exist later in the PDF.
$filterBlock
Return STRICT JSON ONLY (no prose, no markdown fences), matching this exact schema:
[
  {
    "unit": "اسم الوحدة أو الفصل كما ورد في الكتاب",
    "lessons": ["الدرس الأول", "الدرس الثاني"]
  }
]
''';
  }

  /// Step 2 prompt: generates a genuinely exhaustive question bank for ONE unit
  /// covering every lesson, rule, definition, table, example, and key fact.
  static String buildUnitQuestionBankPrompt({
    required CurriculumUnit unit,
    required int unitIndex,
    required int totalUnits,
    required List<String> expectedLanguages,
    String extraInstructions = '',
  }) {
    final isEnglishOnly = expectedLanguages.length == 1 &&
        expectedLanguages.first == 'en';
    final langHint = isEnglishOnly
        ? 'English'
        : 'Arabic (preserving English terms, symbols, and formulas exactly as in the source PDF)';
    final lessonsBlock = unit.lessons.isEmpty
        ? (isEnglishOnly
            ? '- Cover EVERY lesson, section, definition, table, and key concept in this unit.'
            : '- غطِّ كل درس وموضوع وتعريف وجدول ونقطة أساسية داخل هذه الوحدة بالكامل.')
        : unit.lessons.map((l) => '- $l').join('\n');
    final trimmedExtra = extraInstructions.trim();
    final extraBlock = trimmedExtra.isEmpty
        ? ''
        : '\nAdditional user instructions:\n$trimmedExtra\n';

    final headingTitle = isEnglishOnly
        ? 'Unit $unitIndex/$totalUnits: ${unit.title}'
        : 'الوحدة $unitIndex من $totalUnits: ${unit.title}';
    final keyTitle = isEnglishOnly
        ? 'Answer Key — ${unit.title}'
        : 'نموذج إجابة — ${unit.title}';
    final qHeader = isEnglishOnly ? 'Question' : 'رقم السؤال';
    final aHeader = isEnglishOnly ? 'Correct Answer' : 'الإجابة النموذجية';

    return '''
You are an expert curriculum examiner creating an EXHAUSTIVE, FULL-COVERAGE question bank strictly from the attached PDF(s).
Focus EXCLUSIVELY on this unit (do NOT skip to other units and do NOT summarize briefly):
**$headingTitle**

Lessons / topics that MUST ALL be covered inside this unit:
$lessonsBlock

Respond in: $langHint.

MANDATORY QUESTION VOLUME PER LESSON (do NOT stop early, do NOT give only samples):
- Multiple Choice (4 choices: أ/ب/ج/د or A/B/C/D): **at least 6–8 questions per lesson**
- True or False (with brief correction for false statements in the answer key): **at least 5–6 questions per lesson**
- Fill in the Blanks / Complete (أكمل): **at least 5–6 questions per lesson**
- Short Essay / Explain / Why / Compare / Application / Problem-solving: **at least 3–5 questions per lesson**

If a lesson is rich with definitions, laws, dates, tables, or examples, write MORE questions so NO important fact is left untested.
$extraBlock
Formatting rules (Rich Markdown):
- Start with: `# $headingTitle`
- Group questions clearly by lesson (`## <Lesson Title>`), then by question type (`### اختيار من متعدد`, `### صح أم خطأ`, `### أكمل`, `### أسئلة مقالية وتطبيقية` — or English equivalents).
- Number EVERY question continuously within the unit (1, 2, 3, ...) so the Answer Key maps cleanly to every question number!
- Do NOT write answers underneath the questions.
- After the very last question of this unit, insert `[[PAGE_BREAK]]` on its own line.
- Start the answer key page with: `# $keyTitle`
- Include a complete Markdown table covering EVERY single question number:
| $qHeader | $aHeader |
| --- | --- |
- Do NOT invent facts outside the attached PDFs. No meta commentary.
''';
  }

  /// Exhaustive single-shot fallback prompt used only if syllabus JSON parsing returns empty.
  static String buildComprehensiveQuestionBankFallbackPrompt({
    required List<String> fileNames,
    required List<String> expectedLanguages,
    String extraInstructions = '',
  }) {
    final isEnglishOnly = expectedLanguages.length == 1 &&
        expectedLanguages.first == 'en';
    final langHint = isEnglishOnly
        ? 'English'
        : 'Arabic (preserving English terms, symbols, and formulas exactly as in the source PDF)';
    final trimmedExtra = extraInstructions.trim();
    final extraBlock = trimmedExtra.isEmpty
        ? ''
        : '\nAdditional user instructions:\n$trimmedExtra\n';

    return '''
You are an expert curriculum examiner creating an EXHAUSTIVE, FULL-TERM question bank covering 100% of the attached PDF(s) from the FIRST page to the LAST page: ${fileNames.join(' | ')}.
Respond in: $langHint.

CRITICAL COMPLETENESS RULES:
- Do NOT give a short sample! Cover EVERY unit, EVERY chapter, and EVERY lesson in the attached PDF(s) — including middle and final units.
- For EACH lesson, generate:
  - At least 5–6 Multiple Choice questions (4 options each)
  - At least 4–5 True / False questions
  - At least 4–5 Fill-in-the-Blank questions
  - At least 3–4 Short Essay / Explain / Compare / Application questions
- Group clearly by Unit (`# ...`) and Lesson (`## ...`).
- Number questions continuously.
- After ALL questions end, add `[[PAGE_BREAK]]` and a complete Markdown Answer Key table covering EVERY question number.
$extraBlock
- Do NOT invent facts outside the attached PDFs. No meta commentary.
''';
  }

  /// Normalizes free-form question type strings into `'mcq' | 'tf' | 'complete' | 'essay'`.
  static String normalizeQuestionType(String raw) {
    final t = raw.trim().toLowerCase();
    if (t.contains('mcq') ||
        t.contains('choice') ||
        t.contains('اختيار') ||
        t.contains('متعدد')) {
      return 'mcq';
    }
    if (t == 'tf' ||
        t.contains('true') ||
        t.contains('false') ||
        t.contains('صح') ||
        t.contains('خطأ')) {
      return 'tf';
    }
    if (t.contains('complete') ||
        t.contains('blank') ||
        t.contains('fill') ||
        t.contains('أكمل') ||
        t.contains('اكمل')) {
      return 'complete';
    }
    return 'essay';
  }

  /// Parses structured question JSON returned per unit.
  /// Tolerates Markdown code fences and skips empty/malformed entries safely.
  static List<CurriculumQuestion> parseCurriculumQuestions(
    String rawText, {
    String fallbackUnit = '',
  }) {
    var cleaned = rawText.trim();
    if (cleaned.startsWith('```')) {
      cleaned = cleaned
          .replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '')
          .replaceFirst(RegExp(r'\s*```$'), '')
          .trim();
    }
    final startIdx = cleaned.indexOf('[');
    final endIdx = cleaned.lastIndexOf(']');
    if (startIdx == -1 || endIdx <= startIdx) return const [];

    try {
      final decoded = jsonDecode(cleaned.substring(startIdx, endIdx + 1));
      if (decoded is! List) return const [];
      final out = <CurriculumQuestion>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final question = (item['question'] ?? item['q'] ?? '').toString().trim();
        final answer = (item['answer'] ?? item['a'] ?? '').toString().trim();
        if (question.isEmpty || answer.isEmpty) continue;
        final rawType = (item['type'] ?? 'essay').toString();
        final unit = (item['unit'] ?? fallbackUnit).toString().trim();
        final lesson = (item['lesson'] ?? '').toString().trim();
        final rawOpts = item['options'];
        final options = rawOpts is List
            ? rawOpts
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .toList()
            : const <String>[];
        out.add(
          CurriculumQuestion(
            type: normalizeQuestionType(rawType),
            unit: unit.isNotEmpty ? unit : fallbackUnit,
            lesson: lesson,
            question: question,
            answer: answer,
            options: options,
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Prompt requesting a comprehensive JSON array of questions for ONE unit
  /// so Dart can genuinely shuffle across ALL units and keep one unified Answer Key.
  static String buildUnitQuestionsJsonPrompt({
    required CurriculumUnit unit,
    required int unitIndex,
    required int totalUnits,
    required List<String> expectedLanguages,
    String extraInstructions = '',
  }) {
    final isEnglishOnly = expectedLanguages.length == 1 &&
        expectedLanguages.first == 'en';
    final langHint = isEnglishOnly
        ? 'English'
        : 'Arabic (preserving English terms, symbols, and formulas exactly as in the source PDF)';
    final lessonsBlock = unit.lessons.isEmpty
        ? '- Cover EVERY lesson, definition, table, and key fact in this unit.'
        : unit.lessons.map((l) => '- $l').join('\n');
    final trimmedExtra = extraInstructions.trim();
    final extraBlock = trimmedExtra.isEmpty
        ? ''
        : '\nAdditional user instructions:\n$trimmedExtra\n';

    return '''
You are an expert curriculum examiner extracting an EXHAUSTIVE question bank strictly from the attached PDF(s).
Focus EXCLUSIVELY on this unit:
Unit $unitIndex/$totalUnits: ${unit.title}

Lessons / topics that MUST ALL be covered:
$lessonsBlock

Respond in: $langHint.

MANDATORY MINIMUM VOLUME PER LESSON:
- "mcq" (4 choices in "options"): at least 5–6 questions per lesson
- "tf" (True or False, brief correction if false in "answer"): at least 4–5 questions per lesson
- "complete" (Fill in the blank using ______): at least 4–5 questions per lesson
- "essay" (Explain / Why / Compare / Application / Problem): at least 3–4 questions per lesson
$extraBlock
Return STRICT JSON ONLY (no prose, no markdown fences, no commentary), matching this exact schema:
[
  {
    "type": "mcq",
    "unit": "${unit.title}",
    "lesson": "اسم الدرس",
    "question": "نص السؤال فقط بدون الاختيارات",
    "options": ["أ) ...", "ب) ...", "ج) ...", "د) ..."],
    "answer": "ب) الإجابة الصحيحة"
  }
]
Do NOT invent facts outside the attached PDF(s).
''';
  }

  /// Formats collected questions into clean Rich Markdown:
  /// - When [shuffleAcrossCurriculum] is true: genuinely shuffles questions across
  ///   ALL units inside each question type (MCQ, T/F, Complete, Essay), renumbers
  ///   continuously 1..N, and builds ONE unified Answer Key table at the end.
  /// - When false: groups sequentially by unit.
  /// - Appends an honest warning note if any unit failed after retries.
  static String formatQuestionBankMarkdown({
    required List<CurriculumQuestion> questions,
    required List<String> expectedLanguages,
    required bool shuffleAcrossCurriculum,
    List<String> missedUnits = const [],
    math.Random? random,
  }) {
    final isEnglishOnly = expectedLanguages.length == 1 &&
        expectedLanguages.first == 'en';
    final rng = random ?? math.Random();
    final unitsCovered = questions
        .map((q) => q.unit.trim())
        .where((u) => u.isNotEmpty)
        .toSet()
        .length;

    final typeOrder = const ['mcq', 'tf', 'complete', 'essay'];
    String typeLabel(String type) {
      if (isEnglishOnly) {
        return switch (type) {
          'mcq' => 'Section 1: Multiple Choice',
          'tf' => 'Section 2: True or False',
          'complete' => 'Section 3: Fill in the Blanks',
          _ => 'Section 4: Short Essay & Application',
        };
      }
      return switch (type) {
        'mcq' => 'أولاً: اختر الإجابة الصحيحة',
        'tf' => 'ثانياً: ضع علامة (✓) أو (✗) أمام العبارات التالية',
        'complete' => 'ثالثاً: أكمل العبارات التالية بالكلمة المناسبة',
        _ => 'رابعاً: الأسئلة المقالية والتطبيقية',
      };
    }

    String shortTypeLabel(String type) {
      if (isEnglishOnly) {
        return switch (type) {
          'mcq' => 'MCQ',
          'tf' => 'T/F',
          'complete' => 'Complete',
          _ => 'Essay',
        };
      }
      return switch (type) {
        'mcq' => 'اختيار',
        'tf' => 'صح/خطأ',
        'complete' => 'أكمل',
        _ => 'مقالي',
      };
    }

    final countsByType = <String, int>{
      for (final type in typeOrder)
        type: questions.where((q) => q.type == type).length,
    };

    final buf = StringBuffer();
    final title = isEnglishOnly
        ? '# Comprehensive Question Bank'
        : '# بنك الأسئلة الشامل لكامل المنهج';
    buf.writeln(title);
    buf.writeln();

    // Clean summary callout card (parsed into a styled callout box by RichMarkdownParser)
    if (isEnglishOnly) {
      buf.writeln(
        '> **Total Questions:** ${questions.length}  •  **Units Covered:** $unitsCovered  •  **Order:** ${shuffleAcrossCurriculum ? 'Shuffled across entire curriculum' : 'Grouped by unit'}',
      );
      buf.writeln(
        '> **Breakdown:** MCQ (${countsByType['mcq']})  •  T/F (${countsByType['tf']})  •  Complete (${countsByType['complete']})  •  Essay (${countsByType['essay']})',
      );
    } else {
      buf.writeln(
        '> **إجمالي الأسئلة:** ${questions.length} سؤالاً  •  **الوحدات المغطاة:** $unitsCovered  •  **الترتيب:** ${shuffleAcrossCurriculum ? 'عشوائي شامل لكامل المنهج' : 'مرتب حسب الوحدات'}',
      );
      buf.writeln(
        '> **التوزيع:** اختيار من متعدد (${countsByType['mcq']})  •  صح وخطأ (${countsByType['tf']})  •  أكمل (${countsByType['complete']})  •  مقالي (${countsByType['essay']})',
      );
    }
    buf.writeln();

    final answerRows = <({int number, CurriculumQuestion item})>[];
    var qNum = 1;

    String cleanCell(String input) => input
        .replaceAll('|', ' / ')
        .replaceAll('\n', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    String normalizeOptionLine(String opt, int index) {
      final cleaned = opt.trim();
      final prefixRe = RegExp(r'^[\(\[]?([أابجدهـA-Da-d])[\)\]\.\-]\s*');
      final m = prefixRe.firstMatch(cleaned);
      if (m != null) {
        final label = m.group(1)!;
        final body = cleaned.substring(m.end).trim();
        return '- **$label)** $body';
      }
      const arLabels = ['أ', 'ب', 'ج', 'د', 'هـ'];
      const enLabels = ['A', 'B', 'C', 'D', 'E'];
      final labels = isEnglishOnly ? enLabels : arLabels;
      final label = index < labels.length ? labels[index] : '${index + 1}';
      return '- **$label)** $cleaned';
    }

    void writeQuestion(CurriculumQuestion q) {
      var qText = q.question.trim();
      if (q.type == 'tf' && !qText.contains('(    )') && !qText.contains('(   )')) {
        qText = '$qText  (        )';
      } else if (q.type == 'complete') {
        qText = qText.replaceAll(RegExp(r'_{2,}'), '________________');
      }
      buf.writeln('**$qNum.** $qText');
      if (q.type == 'mcq' && q.options.isNotEmpty) {
        for (var i = 0; i < q.options.length; i++) {
          buf.writeln(normalizeOptionLine(q.options[i], i));
        }
      } else if (q.type == 'essay') {
        buf.writeln(
          isEnglishOnly
              ? 'Answer: __________________________________________________'
              : 'الإجابة: __________________________________________________',
        );
      }
      buf.writeln();
      answerRows.add((number: qNum, item: q));
      qNum++;
    }

    if (shuffleAcrossCurriculum) {
      for (final type in typeOrder) {
        final bucket = questions.where((q) => q.type == type).toList();
        if (bucket.isEmpty) continue;
        bucket.shuffle(rng);
        buf.writeln('## ${typeLabel(type)} (${bucket.length})');
        buf.writeln();
        for (final q in bucket) {
          writeQuestion(q);
        }
      }
    } else {
      final unitNames = <String>[];
      for (final q in questions) {
        final u = q.unit.trim().isEmpty
            ? (isEnglishOnly ? 'General' : 'عام')
            : q.unit.trim();
        if (!unitNames.contains(u)) unitNames.add(u);
      }
      for (final unitName in unitNames) {
        final unitQs = questions.where((q) {
          final u = q.unit.trim().isEmpty
              ? (isEnglishOnly ? 'General' : 'عام')
              : q.unit.trim();
          return u == unitName;
        }).toList();
        buf.writeln('## $unitName (${unitQs.length})');
        buf.writeln();
        for (final type in typeOrder) {
          final bucket = unitQs.where((q) => q.type == type).toList();
          if (bucket.isEmpty) continue;
          buf.writeln('### ${typeLabel(type)} (${bucket.length})');
          buf.writeln();
          for (final q in bucket) {
            writeQuestion(q);
          }
        }
      }
    }

    if (missedUnits.isNotEmpty) {
      buf.writeln();
      final missedList = missedUnits.join('، ');
      buf.writeln(
        isEnglishOnly
            ? '> **Notice:** The following unit(s) could not be completed due to temporary service limits — please retry for them: $missedList'
            : '> **تنبيه:** تعذر إكمال الوحدات التالية بسبب ضغط مؤقت على الخدمة — يمكنك إعادة المحاولة لها منفردة: $missedList',
      );
    }

    buf.writeln();
    buf.writeln('[[PAGE_BREAK]]');
    buf.writeln();
    buf.writeln(
      isEnglishOnly ? '# Unified Answer Key' : '# نموذج الإجابة النموذجي الموحّد',
    );
    buf.writeln();
    buf.writeln(
      isEnglishOnly
          ? '> Answers are numbered sequentially to match the questions above (${answerRows.length} answers).'
          : '> الإجابات مرتبة بنفس أرقام الأسئلة أعلاه — إجمالي: ${answerRows.length} إجابة نموذجية.',
    );
    buf.writeln();
    buf.writeln(
      isEnglishOnly
          ? '| # | Type | Correct Answer | Unit |'
          : '| رقم | النوع | الإجابة النموذجية | الوحدة |',
    );
    buf.writeln('| --- | --- | --- | --- |');
    for (final row in answerRows) {
      final cleanAns = cleanCell(row.item.answer);
      final cleanUnit = cleanCell(row.item.unit);
      buf.writeln(
        '| **${row.number}** | ${shortTypeLabel(row.item.type)} | $cleanAns | $cleanUnit |',
      );
    }

    return buf.toString().trim();
  }

  /// Generates a comprehensive, full-curriculum question bank using a resilient 2-stage pipeline:
  /// 1. Scans the entire PDF(s) once to extract ALL units & lessons (reusing cached 48h `file_uri`).
  /// 2. Generates structured JSON questions PER UNIT with retry + backoff so later units are NOT dropped.
  /// 3. Optionally shuffles questions across ALL units via Dart `Random()` and builds ONE unified Answer Key.
  Future<List<PageLayout>> runComprehensiveQuestionBank({
    required List<GeminiPdfInput> pdfInputs,
    required List<String> expectedLanguages,
    String extraInstructions = '',
    bool shuffleAcrossCurriculum = true,
    void Function(String statusLabel)? onStatus,
  }) async {
    final apiKey = await _effectiveGeminiKey();
    if (apiKey == null || apiKey.isEmpty) {
      throw const AppFailure(
        'مفتاح خدمة التحويل غير مفعّل — يرجى إضافته من الإعدادات أولاً.',
        code: 'no_key',
      );
    }
    if (pdfInputs.isEmpty) {
      throw const AppFailure(
        'يرجى اختيار ملف واحد على الأقل.',
        code: 'empty_files',
      );
    }
    final totalBytes =
        pdfInputs.fold<int>(0, (sum, item) => sum + item.bytes.length);
    if (totalBytes > 200 * 1024 * 1024) {
      throw const AppFailure(
        'الحجم الإجمالي للملفات المحددة يتجاوز الحد المسموح (200 ميجابايت). يرجى اختيار ملفات أقل.',
        code: 'size_limit',
      );
    }

    final modelId =
        await keyStorage.readGeminiModel() ?? AppConstants.defaultGeminiModel;
    final fileNames = pdfInputs.map((e) => e.displayName).toList();

    // Upload once (or reuse cached 48h file_uri) for ALL subsequent unit calls!
    final pdfParts = await _buildPdfParts(
      apiKey: apiKey,
      inputs: pdfInputs,
      onStatus: onStatus,
    );

    // Stage 1: Scan full syllabus (units + lessons) with retry
    onStatus?.call('فحص فهرس المنهج بالكامل (الوحدات والدروس)…');
    List<CurriculumUnit> units = const [];
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final syllabusPrompt = buildSyllabusExtractionPrompt(
          fileNames: fileNames,
          extraInstructions: extraInstructions,
        );
        final rawSyllabus = await _callGeminiPartsText(
          apiKey: apiKey,
          modelId: modelId,
          parts: [
            {'text': syllabusPrompt},
            ...pdfParts,
          ],
          timeout: const Duration(seconds: 120),
        );
        units = parseCurriculumUnits(rawSyllabus);
        if (units.isNotEmpty) break;
      } catch (_) {
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(seconds: 3));
        }
      }
    }

    // Fallback if no structured units could be extracted
    if (units.isEmpty) {
      onStatus?.call('توليد بنك أسئلة شامل لكل المنهج…');
      final fallbackPrompt = buildComprehensiveQuestionBankFallbackPrompt(
        fileNames: fileNames,
        expectedLanguages: expectedLanguages,
        extraInstructions: extraInstructions,
      );
      final rawMarkdown = await _callGeminiPartsText(
        apiKey: apiKey,
        modelId: modelId,
        parts: [
          {'text': fallbackPrompt},
          ...pdfParts,
        ],
        timeout: const Duration(seconds: 240),
      );
      final pages = RichMarkdownParser.parseMultiPage(
        rawMarkdown,
        engineUsed: 'curriculum-qbank',
      );
      if (pages.isEmpty) {
        throw const AppFailure(
          'لم يتم إرجاع أي محتوى من الملفات المحددة.',
          code: 'empty_pages',
        );
      }
      return pages;
    }

    // Stage 2: Collect structured JSON questions per unit with spacing + retry/backoff
    final allQuestions = <CurriculumQuestion>[];
    final fallbackMarkdownSections = <String>[];
    final missedUnits = <String>[];
    Object? lastError;

    for (var i = 0; i < units.length; i++) {
      final unit = units[i];
      if (i > 0) {
        // Gentle spacing avoids hitting Gemini per-minute rate limits (429)
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      }

      var unitSucceeded = false;
      for (var attempt = 0; attempt < 3; attempt++) {
        onStatus?.call(
          attempt == 0
              ? 'توليد أسئلة الوحدة ${i + 1} من ${units.length}: ${unit.title}…'
              : 'إعادة محاولة الوحدة ${i + 1} من ${units.length} (${attempt + 1}/3): ${unit.title}…',
        );
        try {
          final unitPrompt = buildUnitQuestionsJsonPrompt(
            unit: unit,
            unitIndex: i + 1,
            totalUnits: units.length,
            expectedLanguages: expectedLanguages,
            extraInstructions: extraInstructions,
          );
          final rawJson = await _callGeminiPartsText(
            apiKey: apiKey,
            modelId: modelId,
            parts: [
              {'text': unitPrompt},
              ...pdfParts,
            ],
            timeout: const Duration(seconds: 210),
          );
          final parsed = parseCurriculumQuestions(
            rawJson,
            fallbackUnit: unit.title,
          );
          if (parsed.isNotEmpty) {
            allQuestions.addAll(parsed);
            unitSucceeded = true;
            break;
          }
          // If Gemini returned plain Markdown instead of JSON, keep it rather than losing the unit
          if (rawJson.trim().length > 80) {
            fallbackMarkdownSections.add(rawJson.trim());
            unitSucceeded = true;
            break;
          }
        } catch (e) {
          lastError = e;
          if (attempt < 2) {
            final delaySec = attempt == 0 ? 4 : 8;
            onStatus?.call(
              'انتظار مؤقت ($delaySec ث) ثم استكمال الوحدة ${i + 1}…',
            );
            await Future<void>.delayed(Duration(seconds: delaySec));
          }
        }
      }

      if (!unitSucceeded) {
        missedUnits.add(unit.title);
      }
    }

    if (allQuestions.isEmpty && fallbackMarkdownSections.isEmpty) {
      throw lastError ??
          const AppFailure(
            'تعذر توليد بنك الأسئلة لأي وحدة في المنهج.',
            code: 'qbank_failed',
          );
    }

    final combinedMarkdown = allQuestions.isNotEmpty
        ? [
            formatQuestionBankMarkdown(
              questions: allQuestions,
              expectedLanguages: expectedLanguages,
              shuffleAcrossCurriculum: shuffleAcrossCurriculum,
              missedUnits: missedUnits,
            ),
            if (fallbackMarkdownSections.isNotEmpty)
              fallbackMarkdownSections.join('\n\n[[PAGE_BREAK]]\n\n'),
          ].join('\n\n[[PAGE_BREAK]]\n\n')
        : fallbackMarkdownSections.join('\n\n[[PAGE_BREAK]]\n\n');

    final pages = RichMarkdownParser.parseMultiPage(
      combinedMarkdown,
      engineUsed: 'curriculum-qbank',
    );
    if (pages.isEmpty) {
      throw const AppFailure(
        'لم يتم إرجاع أي محتوى من الملفات المحددة.',
        code: 'empty_pages',
      );
    }
    return pages;
  }

  /// Builds the prompt for automatically solving worksheet/booklet questions
  /// in either [AutoSolveMode.inline] (answer directly under each question) or
  /// [AutoSolveMode.answerKey] (all questions first, then a concise answer key page).
  static String buildAutoSolvePrompt({
    required String documentText,
    required AutoSolveMode mode,
    required List<String> expectedLanguages,
    List<String> referenceFileNames = const [],
    String extraInstructions = '',
  }) {
    final isArabicOnly = expectedLanguages.length == 1 &&
        expectedLanguages.first == 'ar';
    final isEnglishOnly = expectedLanguages.length == 1 &&
        expectedLanguages.first == 'en';
    final langHint = isArabicOnly
        ? 'Arabic'
        : isEnglishOnly
            ? 'English'
            : 'Arabic (preserving English terms, symbols, and numbers exactly as in the questions)';
    final answerLabel = isEnglishOnly ? 'Answer' : 'الإجابة';
    final keyTitle = isEnglishOnly ? 'Answer Key' : 'نموذج الإجابة';
    final qHeader = isEnglishOnly ? 'Question #' : 'رقم السؤال';
    final aHeader = isEnglishOnly ? 'Answer' : 'الإجابة';
    final disclaimer = isEnglishOnly
        ? 'Note: Answers are AI-generated suggestions — please review before relying on them.'
        : 'ملاحظة: الإجابات مقترحة بالذكاء الاصطناعي — يُنصح بمراجعتها قبل الاعتماد عليها.';

    final hasRefs = referenceFileNames.isNotEmpty;
    final refBlock = hasRefs
        ? '''
Reference curriculum PDF file(s) attached: ${referenceFileNames.join(' | ')}.
- Prioritize terminology, definitions, rules, formulas, and model wording from the attached reference PDF(s) whenever relevant.
- If a specific question is not covered by the attached PDF(s), solve it accurately using standard subject knowledge and mark it briefly with "(من خارج المرجع)" if helpful.'''
        : '''
No reference curriculum PDF is attached.
- Solve every question accurately using clear, standard academic knowledge appropriate to the question's language and level.''';

    final layoutBlock = mode == AutoSolveMode.inline
        ? '''
Output layout mode: INLINE (answer directly underneath each question).
- Keep EVERY original question intact, numbered, and in its exact original order (including MCQ choices, True/False, fill-in-the-blank, and essay prompts).
- Immediately underneath each question, add a separate line starting with: `**$answerLabel:** ` followed by the direct, accurate answer.
- For math/physics/calculation problems, show concise step-by-step work after the final result or lead clearly to the final result.
- Do NOT omit any question or change the question text.'''
        : '''
Output layout mode: ANSWER KEY AT THE END (do NOT reveal answers under the questions).
- First, output ALL original questions cleanly in their exact original order and numbering WITHOUT writing any answers underneath them.
- After the very last question, insert the exact marker `[[PAGE_BREAK]]` on its own line.
- Start the new page with `# $keyTitle`.
- Provide a concise Markdown table mapping every question number to its direct answer:
| $qHeader | $aHeader |
| --- | --- |
- Keep every answer direct and brief (e.g., letter/choice, True/False, short fill-in word, final numeric result with unit, or crisp 1-line summary for essay items).''';

    final trimmedExtra = extraInstructions.trim();
    final extraBlock = trimmedExtra.isEmpty
        ? ''
        : '\nAdditional user instructions:\n$trimmedExtra\n';

    return '''
You are an expert teacher and exam-solving assistant.
Analyze the worksheet / booklet questions below and solve EVERY question accurately.
Respond in: $langHint.

$refBlock

$layoutBlock
$extraBlock
Formatting rules:
- Return clean, ready-to-export Rich Markdown only (no meta commentary, no intro sentence):
  - `# Main Title`
  - `## Section Heading` (preserve section headers from the worksheet)
  - `- bullet` or `1. numbered item`
  - `**bold**` for labels like `$answerLabel:` and final choices/results
  - Proper Markdown tables where requested
- At the very end of the document, add this single line in italics:
  *$disclaimer*

Worksheet / booklet text to solve:
"""
$documentText
"""
''';
  }

  /// Automatically solves questions in [documentText] using Gemini, either
  /// directly or grounded in optional attached curriculum PDF references.
  /// Large reference PDFs (e.g. 35 MB per grade) are uploaded via Gemini Files API
  /// and cached for up to 48 hours via [GeminiPdfInput.onUploaded].
  Future<List<PageLayout>> solveDocumentQuestions({
    required String documentText,
    required AutoSolveMode mode,
    required List<String> expectedLanguages,
    List<Uint8List> referencePdfBytesList = const [],
    List<String> referenceFileNames = const [],
    List<GeminiPdfInput>? referencePdfInputs,
    String extraInstructions = '',
    void Function(String statusLabel)? onStatus,
  }) async {
    final cleanText = documentText.trim();
    if (cleanText.isEmpty) {
      throw const AppFailure(
        'لا يوجد نص أسئلة في هذا المستند لحله.',
        code: 'empty_document',
      );
    }

    final apiKey = await _effectiveGeminiKey();
    if (apiKey == null || apiKey.isEmpty) {
      throw const AppFailure(
        'مفتاح خدمة التحويل غير مفعّل — يرجى إضافته من الإعدادات أولاً.',
        code: 'no_key',
      );
    }

    final inputs = referencePdfInputs ??
        [
          for (var i = 0; i < referencePdfBytesList.length; i++)
            GeminiPdfInput(
              displayName: i < referenceFileNames.length
                  ? referenceFileNames[i]
                  : 'ref_$i.pdf',
              bytes: referencePdfBytesList[i],
            ),
        ];

    final totalBytes =
        inputs.fold<int>(0, (sum, item) => sum + item.bytes.length);
    if (totalBytes > 200 * 1024 * 1024) {
      throw const AppFailure(
        'الحجم الإجمالي لملفات المرجع المحددة يتجاوز الحد المسموح (200 ميجابايت). يرجى اختيار ملفات أقل.',
        code: 'size_limit',
      );
    }

    final modelId =
        await keyStorage.readGeminiModel() ?? AppConstants.defaultGeminiModel;

    final prompt = buildAutoSolvePrompt(
      documentText: cleanText,
      mode: mode,
      expectedLanguages: expectedLanguages,
      referenceFileNames: inputs.map((e) => e.displayName).toList(),
      extraInstructions: extraInstructions,
    );

    final pdfParts = inputs.isEmpty
        ? const <Map<String, dynamic>>[]
        : await _buildPdfParts(
            apiKey: apiKey,
            inputs: inputs,
            onStatus: onStatus,
          );
    final parts = <Map<String, dynamic>>[
      {'text': prompt},
      ...pdfParts,
    ];

    onStatus?.call('حل الأسئلة وتنسيق الإجابات…');
    final rawMarkdown = await _callGeminiPartsText(
      apiKey: apiKey,
      modelId: modelId,
      parts: parts,
      timeout: const Duration(seconds: 210),
    );

    final engineTag = mode == AutoSolveMode.inline
        ? 'gemini-solve-inline'
        : 'gemini-solve-key';
    final pages = RichMarkdownParser.parseMultiPage(
      rawMarkdown,
      engineUsed: engineTag,
    );
    if (pages.isEmpty) {
      throw const AppFailure(
        'لم يتم إرجاع أي إجابات من الخدمة.',
        code: 'empty_pages',
      );
    }
    return pages;
  }

  /// Builds Gemini content parts for PDFs:
  /// - Reuses cached `file_uri` if still valid (zero re-upload for 48h).
  /// - Uploads via Gemini Files API for large PDFs (> 10 MB) or large batches (> 15 MB).
  /// - Sends small PDFs inline as Base64 for instant single-request execution.
  Future<List<Map<String, dynamic>>> _buildPdfParts({
    required String apiKey,
    required List<GeminiPdfInput> inputs,
    void Function(String statusLabel)? onStatus,
  }) async {
    final totalBytes =
        inputs.fold<int>(0, (sum, item) => sum + item.bytes.length);
    final forceFilesApi = totalBytes > 15 * 1024 * 1024;
    final parts = <Map<String, dynamic>>[];

    for (final item in inputs) {
      if (item.hasValidCachedUri()) {
        parts.add({
          'file_data': {
            'mime_type': 'application/pdf',
            'file_uri': item.cachedFileUri!.trim(),
          },
        });
        continue;
      }

      final useFilesApi =
          forceFilesApi || item.bytes.length > 10 * 1024 * 1024;
      if (!useFilesApi) {
        parts.add({
          'inline_data': {
            'mime_type': 'application/pdf',
            'data': base64Encode(item.bytes),
          },
        });
        continue;
      }

      onStatus?.call('رفع ملف المرجع الكبير (${item.displayName})…');
      final uploaded = await uploadPdfToGeminiFilesApi(
        apiKey: apiKey,
        pdfBytes: item.bytes,
        displayName: item.displayName,
        onStatus: onStatus,
      );
      if (item.onUploaded != null) {
        try {
          await item.onUploaded!(uploaded);
        } catch (_) {}
      }
      parts.add({
        'file_data': {
          'mime_type': 'application/pdf',
          'file_uri': uploaded.fileUri,
        },
      });
    }

    return parts;
  }

  /// Extracts a concise human-readable message from a Gemini API error body.
  String _extractGoogleErrorMessage(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return '';
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map<String, dynamic>) {
        final err = decoded['error'];
        if (err is Map<String, dynamic>) {
          final msg = err['message']?.toString().trim() ?? '';
          if (msg.isNotEmpty) {
            return msg.length > 180 ? '${msg.substring(0, 180)}…' : msg;
          }
        }
      }
    } catch (_) {}
    final singleLine = trimmed.replaceAll(RegExp(r'\s+'), ' ');
    return singleLine.length > 180
        ? '${singleLine.substring(0, 180)}…'
        : singleLine;
  }

  /// Uploads a PDF binary (up to 2 GB) via Gemini's official resumable Files API
  /// using 8 MB chunks with automatic retry, then waits until Google finishes
  /// processing it (`state == ACTIVE`).
  Future<GeminiUploadedFile> uploadPdfToGeminiFilesApi({
    required String apiKey,
    required Uint8List pdfBytes,
    required String displayName,
    void Function(String statusLabel)? onStatus,
  }) async {
    final safeDisplayName =
        displayName.trim().isEmpty ? 'reference.pdf' : displayName.trim();
    final startUri = Uri.parse(
      'https://generativelanguage.googleapis.com/upload/v1beta/files?key=$apiKey',
    );
    final startResp = await _client
        .post(
          startUri,
          headers: {
            'X-Goog-Upload-Protocol': 'resumable',
            'X-Goog-Upload-Command': 'start',
            'X-Goog-Upload-Header-Content-Length': '${pdfBytes.length}',
            'X-Goog-Upload-Header-Content-Type': 'application/pdf',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'file': {'display_name': safeDisplayName},
          }),
        )
        .timeout(const Duration(seconds: 60));

    if (startResp.statusCode < 200 || startResp.statusCode >= 300) {
      final detail = _extractGoogleErrorMessage(startResp.body);
      throw AppFailure(
        detail.isEmpty
            ? 'تعذر بدء رفع ملف المرجع (HTTP ${startResp.statusCode}).'
            : 'تعذر بدء رفع ملف المرجع (HTTP ${startResp.statusCode}): $detail',
        code: 'file_upload_start_failed',
      );
    }

    final uploadUrl = startResp.headers['x-goog-upload-url'];
    if (uploadUrl == null || uploadUrl.isEmpty) {
      throw const AppFailure(
        'لم يتم استلام رابط الرفع من Gemini Files API.',
        code: 'missing_upload_url',
      );
    }

    // Upload in 8 MB chunks (exact multiple of 256 KB required by Google resumable API)
    const chunkSize = 8 * 1024 * 1024;
    final uploadUri = Uri.parse(uploadUrl);
    var offset = 0;
    String? finalBody;

    while (offset < pdfBytes.length) {
      final end = (offset + chunkSize < pdfBytes.length)
          ? offset + chunkSize
          : pdfBytes.length;
      final isLast = end >= pdfBytes.length;
      final chunk = pdfBytes.sublist(offset, end);
      final pct = ((end / pdfBytes.length) * 100).round();
      onStatus?.call('رفع ملف المرجع ($pct%)…');

      http.Response? chunkResp;
      Object? lastErr;
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          chunkResp = await _client
              .post(
                uploadUri,
                headers: {
                  'Content-Length': '${chunk.length}',
                  'X-Goog-Upload-Offset': '$offset',
                  'X-Goog-Upload-Command':
                      isLast ? 'upload, finalize' : 'upload',
                },
                body: chunk,
              )
              .timeout(const Duration(seconds: 120));
          // 308 is Google's normal response for intermediate resumable chunks.
          if (chunkResp.statusCode == 308 ||
              (chunkResp.statusCode >= 200 && chunkResp.statusCode < 300)) {
            break;
          }
          if (chunkResp.statusCode == 429 ||
              chunkResp.statusCode >= 500) {
            await Future<void>.delayed(Duration(seconds: 2 * (attempt + 1)));
            continue;
          }
          break;
        } catch (e) {
          lastErr = e;
          await Future<void>.delayed(Duration(seconds: 2 * (attempt + 1)));
        }
      }

      if (chunkResp == null) {
        throw AppFailure(
          'انقطع الاتصال أثناء رفع ملف المرجع ($pct%). تأكد من الإنترنت وحاول مرة أخرى. ($lastErr)',
          code: 'file_upload_network_failed',
        );
      }

      if (!isLast && chunkResp.statusCode == 308) {
        offset = end;
        continue;
      }

      if (chunkResp.statusCode < 200 || chunkResp.statusCode >= 300) {
        final detail = _extractGoogleErrorMessage(chunkResp.body);
        throw AppFailure(
          detail.isEmpty
              ? 'فشل رفع ملف المرجع (HTTP ${chunkResp.statusCode}). تأكد من سرعة الإنترنت وحاول مرة أخرى.'
              : 'فشل رفع ملف المرجع (HTTP ${chunkResp.statusCode}): $detail',
          code: 'file_upload_failed',
        );
      }

      finalBody = chunkResp.body;
      offset = end;
    }

    if (finalBody == null || finalBody.trim().isEmpty) {
      throw const AppFailure(
        'لم يتم استلام تأكيد اكتمال رفع ملف المرجع من الخادم.',
        code: 'empty_upload_response',
      );
    }

    final decoded = jsonDecode(finalBody) as Map<String, dynamic>;
    var fileObj = (decoded['file'] as Map<String, dynamic>?) ?? decoded;
    final fileName = fileObj['name']?.toString() ?? '';
    var fileUri = fileObj['uri']?.toString() ?? '';
    var state = fileObj['state']?.toString().toUpperCase() ?? 'ACTIVE';
    var expStr = fileObj['expirationTime']?.toString();

    if (fileName.isNotEmpty && state == 'PROCESSING') {
      onStatus?.call('تجهيز ملف المرجع على خوادم Gemini…');
      for (var attempt = 0; attempt < 45; attempt++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        final pollUri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/$fileName?key=$apiKey',
        );
        final pollResp =
            await _client.get(pollUri).timeout(const Duration(seconds: 30));
        if (pollResp.statusCode >= 200 && pollResp.statusCode < 300) {
          final polled = jsonDecode(pollResp.body) as Map<String, dynamic>;
          fileObj = (polled['file'] as Map<String, dynamic>?) ?? polled;
          state = fileObj['state']?.toString().toUpperCase() ?? 'ACTIVE';
          fileUri = fileObj['uri']?.toString() ?? fileUri;
          expStr = fileObj['expirationTime']?.toString() ?? expStr;
          if (state == 'ACTIVE') break;
          if (state == 'FAILED') {
            throw const AppFailure(
              'فشل Gemini في معالجة ملف المرجع المرفوع.',
              code: 'file_processing_failed',
            );
          }
        }
      }
    }

    if (fileUri.isEmpty) {
      throw const AppFailure(
        'لم يتم إرجاع رابط ملف المرجع بعد الرفع.',
        code: 'missing_file_uri',
      );
    }

    final expiresAt = (expStr != null && expStr.isNotEmpty
            ? DateTime.tryParse(expStr)
            : null) ??
        DateTime.now().toUtc().add(const Duration(hours: 48));

    return GeminiUploadedFile(
      fileUri: fileUri,
      fileName: fileName,
      expiresAt: expiresAt.toUtc(),
    );
  }

  Future<String> _callGeminiPartsText({
    required String apiKey,
    required String modelId,
    required List<Map<String, dynamic>> parts,
    required Duration timeout,
  }) async {
    final modelsToTry = <String>[
      modelId.trim(),
      ...AppConstants.fallbackGeminiModels.where((m) => m != modelId.trim()),
    ];

    AppFailure? lastFailure;
    for (final candidateModel in modelsToTry) {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$candidateModel:generateContent?key=$apiKey',
      );
      final payload = {
        'contents': [
          {'parts': parts},
        ],
        'generationConfig': {
          'temperature': 0.2,
          'maxOutputTokens': 8192,
        },
      };

      final response = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(timeout);

      final errDetail =
          (response.statusCode < 200 || response.statusCode >= 300)
              ? _extractGoogleErrorMessage(response.body)
              : '';

      if (response.statusCode == 404 ||
          response.statusCode == 429 ||
          response.statusCode == 500 ||
          response.statusCode == 503 ||
          response.statusCode == 504) {
        lastFailure = AppFailure(
          errDetail.isEmpty
              ? 'تعذر إتمام الطلب (HTTP ${response.statusCode}).'
              : 'تعذر إتمام الطلب (HTTP ${response.statusCode}): $errDetail',
          code: 'http_${response.statusCode}',
        );
        continue;
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AppFailure(
          errDetail.isEmpty
              ? 'تعذر إتمام الطلب (HTTP ${response.statusCode}).'
              : 'تعذر إتمام الطلب (HTTP ${response.statusCode}): $errDetail',
          code: 'http_${response.statusCode}',
        );
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final candidates = (data['candidates'] as List?) ?? const [];
      if (candidates.isEmpty) {
        throw const AppFailure(
          'لم يرجع الخادم أي نتيجة.',
          code: 'empty_response',
        );
      }
      final content = (candidates.first as Map<String, dynamic>)['content']
          as Map<String, dynamic>?;
      final outParts = (content?['parts'] as List?) ?? const [];
      final rawText = outParts
          .map((p) => (p as Map<String, dynamic>)['text']?.toString() ?? '')
          .join('\n')
          .trim();
      if (rawText.isEmpty) {
        throw const AppFailure(
          'النص الناتج فارغ.',
          code: 'empty_text',
        );
      }
      return rawText;
    }

    throw lastFailure ??
        const AppFailure('تعذر الاتصال بخدمة التحويل حالياً.', code: 'no_model');
  }

  @override
  Future<OcrEngineResult> runPass1({
    required Uint8List imageBytes,
    required OcrRequestContext context,
  }) async {
    final storedUrl = await keyStorage.readBackendUrl();
    final baseUrl = (storedUrl == null || storedUrl.trim().isEmpty)
        ? AppConstants.defaultBackendBaseUrl
        : storedUrl.trim();
    final hasCustomBackend = _isRealBackendUrl(baseUrl);
    final byoKey = await _effectiveGeminiKey();

    // Direct mode (NO Firebase): use Rich Structured Markdown so 100% of Gemini's
    // intelligence goes into Arabic/English accuracy & visual hierarchy (H1/H2/H3,
    // inline bold, tables, callouts, lists) — matching the Gemini App experience!
    if (!hasCustomBackend && byoKey != null && byoKey.isNotEmpty) {
      final modelId =
          await keyStorage.readGeminiModel() ?? AppConstants.defaultGeminiModel;
      final mdText = await _callGeminiText(
        apiKey: byoKey,
        modelId: modelId,
        mimeType: 'image/jpeg',
        dataBytes: imageBytes,
        prompt: OcrPrompts.buildRichMarkdownPrompt(context),
        timeout: AppConstants.ocrRequestTimeout,
      );
      final layout = RichMarkdownParser.parseSinglePage(
        mdText,
        engineUsed: 'gemini-rich-md',
      );
      if (layout.blocks.isEmpty) {
        throw const AppFailure('Gemini returned empty markdown.', code: 'empty_blocks');
      }
      return OcrEngineResult(layout: layout, engineName: 'gemini-rich-md');
    }

    final prompt = OcrPrompts.buildPass1Prompt(context);
    final layout = await _invokeProxy(
      endpoint: '/ocrPass1',
      imageBytes: imageBytes,
      prompt: prompt,
      context: context,
    );
    return OcrEngineResult(layout: layout, engineName: 'gemini-pass1');
  }

  Future<String> _callGeminiText({
    required String apiKey,
    required String modelId,
    required String mimeType,
    required Uint8List dataBytes,
    required String prompt,
    required Duration timeout,
  }) async {
    final modelsToTry = <String>[
      modelId.trim(),
      ...AppConstants.fallbackGeminiModels.where((m) => m != modelId.trim()),
    ];

    AppFailure? lastFailure;
    for (final candidateModel in modelsToTry) {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$candidateModel:generateContent?key=$apiKey',
      );
      final payload = {
        'contents': [
          {
            'parts': [
              {'text': prompt},
              {
                'inline_data': {
                  'mime_type': mimeType,
                  'data': base64Encode(dataBytes),
                },
              },
            ],
          },
        ],
        'generationConfig': {
          'temperature': 0.1,
          'maxOutputTokens': 65536,
        },
      };

      final response = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(timeout);

      if (response.statusCode == 404 ||
          response.statusCode == 429 ||
          response.statusCode == 503) {
        lastFailure = AppFailure(
          'Model $candidateModel returned HTTP ${response.statusCode}: ${response.body}',
          code: 'gemini_http_${response.statusCode}',
        );
        continue;
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AppFailure(
          'Gemini API ($candidateModel) returned HTTP ${response.statusCode}: ${response.body}',
          code: 'gemini_http_${response.statusCode}',
        );
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final candidates = (data['candidates'] as List?) ?? const [];
      if (candidates.isEmpty) {
        throw const AppFailure(
          'Gemini API returned no candidates.',
          code: 'empty_response',
        );
      }
      final content = (candidates.first as Map<String, dynamic>)['content']
          as Map<String, dynamic>?;
      final parts = (content?['parts'] as List?) ?? const [];
      final rawText = parts
          .map((p) => (p as Map<String, dynamic>)['text'] as String? ?? '')
          .join('\n')
          .trim();
      if (rawText.isEmpty) {
        throw const AppFailure(
          'Gemini API returned empty text.',
          code: 'empty_text',
        );
      }
      return rawText;
    }

    throw lastFailure ??
        const AppFailure('No active Gemini model responded.', code: 'no_model');
  }

  @override
  Future<OcrEngineResult> runPass2Verify({
    required Uint8List imageBytes,
    required PageLayout pass1Layout,
    required OcrRequestContext context,
  }) async {
    final prompt = OcrPrompts.buildPass2VerifyPrompt(
      pass1: pass1Layout,
      ctx: context,
    );
    final layout = await _invokeProxy(
      endpoint: '/ocrPass2',
      imageBytes: imageBytes,
      prompt: prompt,
      context: context,
      previousLayout: pass1Layout,
    );
    return OcrEngineResult(layout: layout, engineName: 'gemini-pass2');
  }

  Future<PageLayout> _invokeProxy({
    required String endpoint,
    required Uint8List imageBytes,
    required String prompt,
    required OcrRequestContext context,
    PageLayout? previousLayout,
  }) async {
    final storedUrl = await keyStorage.readBackendUrl();
    final baseUrl = (storedUrl == null || storedUrl.trim().isEmpty)
        ? AppConstants.defaultBackendBaseUrl
        : storedUrl.trim();
    final modelId =
        await keyStorage.readGeminiModel() ?? AppConstants.defaultGeminiModel;
    final byoKey = await _effectiveGeminiKey();

    final hasCustomBackend = _isRealBackendUrl(baseUrl);

    // Direct mode (NO Firebase required!): if a Gemini API key is available
    // (either from Settings or build-time secret) and no Firebase proxy URL is
    // configured, call the official Gemini REST API directly from the phone.
    if (!hasCustomBackend && byoKey != null && byoKey.isNotEmpty) {
      return _invokeGeminiDirect(
        apiKey: byoKey,
        modelId: modelId,
        imageBytes: imageBytes,
        prompt: prompt,
      );
    }

    final uri = Uri.parse('$baseUrl$endpoint');
    final body = {
      'imageBase64': base64Encode(imageBytes),
      'mimeType': 'image/jpeg',
      'modelId': modelId,
      'prompt': prompt,
      'documentType': context.documentType.name,
      'expectedLanguages': context.expectedLanguages,
      'preserveLineBreaks': context.preserveLineBreaks,
      if (previousLayout != null) 'previousLayout': previousLayout.toJson(),
    };

    final response = await _client
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            if (byoKey != null && byoKey.isNotEmpty) 'X-Gemini-Api-Key': byoKey,
          },
          body: jsonEncode(body),
        )
        .timeout(AppConstants.ocrRequestTimeout);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AppFailure(
        'Gemini OCR proxy returned HTTP ${response.statusCode}: ${response.body}',
        code: 'ocr_http_${response.statusCode}',
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final layoutJson =
        (decoded['layout'] as Map<String, dynamic>?) ?? decoded;
    return PageLayout.fromJson(layoutJson);
  }

  Future<PageLayout> _invokeGeminiDirect({
    required String apiKey,
    required String modelId,
    required Uint8List imageBytes,
    required String prompt,
  }) async {
    final modelsToTry = <String>[
      modelId.trim(),
      ...AppConstants.fallbackGeminiModels.where((m) => m != modelId.trim()),
    ];

    AppFailure? lastFailure;
    for (final candidateModel in modelsToTry) {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$candidateModel:generateContent?key=$apiKey',
      );
      final payload = {
        'contents': [
          {
            'parts': [
              {'text': prompt},
              {
                'inline_data': {
                  'mime_type': 'image/jpeg',
                  'data': base64Encode(imageBytes),
                },
              },
            ],
          },
        ],
        'generationConfig': {
          'temperature': 0,
          'responseMimeType': 'application/json',
        },
      };

      final response = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(AppConstants.ocrRequestTimeout);

      // If this model ID is deprecated (404), rate-limited (429), or overloaded (503),
      // immediately rotate to the next model (e.g. gemini-3.5-flash-lite has higher RPM!).
      if (response.statusCode == 404 ||
          response.statusCode == 429 ||
          response.statusCode == 503) {
        lastFailure = AppFailure(
          'Model $candidateModel returned HTTP ${response.statusCode}: ${response.body}',
          code: 'gemini_http_${response.statusCode}',
        );
        continue;
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AppFailure(
          'Gemini API ($candidateModel) returned HTTP ${response.statusCode}: ${response.body}',
          code: 'gemini_http_${response.statusCode}',
        );
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final candidates = (data['candidates'] as List?) ?? const [];
      if (candidates.isEmpty) {
        throw const AppFailure(
          'Gemini API returned no candidates.',
          code: 'empty_response',
        );
      }
      final content =
          (candidates.first as Map<String, dynamic>)['content']
              as Map<String, dynamic>?;
      final parts = (content?['parts'] as List?) ?? const [];
      var rawText = parts.isEmpty
          ? ''
          : ((parts.first as Map<String, dynamic>)['text'] as String? ?? '');
      rawText = rawText.trim();
      if (rawText.startsWith('```')) {
        rawText = rawText
            .replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '')
            .replaceFirst(RegExp(r'\s*```$'), '')
            .trim();
      }
      if (rawText.isEmpty) {
        throw const AppFailure(
          'Gemini API returned empty JSON text.',
          code: 'empty_text',
        );
      }
      final decodedLayout = jsonDecode(rawText) as Map<String, dynamic>;
      final layoutJson =
          (decodedLayout['layout'] as Map<String, dynamic>?) ?? decodedLayout;
      final parsed = PageLayout.fromJson(layoutJson);
      if (parsed.blocks.isEmpty) {
        throw const AppFailure(
          'Gemini JSON contained zero blocks.',
          code: 'empty_blocks',
        );
      }
      return parsed;
    }

    throw lastFailure ??
        const AppFailure('No active Gemini model responded.', code: 'no_model');
  }
}

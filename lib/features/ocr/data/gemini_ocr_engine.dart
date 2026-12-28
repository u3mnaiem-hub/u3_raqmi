import 'dart:convert';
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
  Future<List<PageLayout>> runMultiPdfTask({
    required List<Uint8List> pdfBytesList,
    required List<String> fileNames,
    required String taskPrompt,
    required List<String> expectedLanguages,
  }) async {
    final apiKey = await _effectiveGeminiKey();
    if (apiKey == null || apiKey.isEmpty) {
      throw const AppFailure(
        'مفتاح خدمة التحويل غير مفعّل — يرجى إضافته من الإعدادات أولاً.',
        code: 'no_key',
      );
    }
    if (pdfBytesList.isEmpty) {
      throw const AppFailure(
        'يرجى اختيار ملف واحد على الأقل.',
        code: 'empty_files',
      );
    }
    final totalBytes =
        pdfBytesList.fold<int>(0, (sum, b) => sum + b.length);
    if (totalBytes > 18 * 1024 * 1024) {
      throw const AppFailure(
        'الحجم الإجمالي للملفات المحددة يتجاوز الحد المسموح (18 ميجابايت). يرجى اختيار ملفات أقل أو تقسيم الكتاب إلى وحدات.',
        code: 'size_limit',
      );
    }

    final modelId =
        await keyStorage.readGeminiModel() ?? AppConstants.defaultGeminiModel;

    final langHint = expectedLanguages.length == 1
        ? (expectedLanguages.first == 'ar' ? 'Arabic' : 'English')
        : 'Arabic (preserving English terms where used in the source)';

    final namesList = fileNames.join(' | ');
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

    final parts = <Map<String, dynamic>>[
      {'text': prompt},
      for (final bytes in pdfBytesList)
        {
          'inline_data': {
            'mime_type': 'application/pdf',
            'data': base64Encode(bytes),
          },
        },
    ];

    final rawMarkdown = await _callGeminiPartsText(
      apiKey: apiKey,
      modelId: modelId,
      parts: parts,
      timeout: const Duration(seconds: 180),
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
  Future<List<PageLayout>> solveDocumentQuestions({
    required String documentText,
    required AutoSolveMode mode,
    required List<String> expectedLanguages,
    List<Uint8List> referencePdfBytesList = const [],
    List<String> referenceFileNames = const [],
    String extraInstructions = '',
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

    final totalBytes =
        referencePdfBytesList.fold<int>(0, (sum, b) => sum + b.length);
    if (totalBytes > 18 * 1024 * 1024) {
      throw const AppFailure(
        'الحجم الإجمالي لملفات المرجع المحددة يتجاوز الحد المسموح (18 ميجابايت). يرجى اختيار ملفات أقل.',
        code: 'size_limit',
      );
    }

    final modelId =
        await keyStorage.readGeminiModel() ?? AppConstants.defaultGeminiModel;

    final prompt = buildAutoSolvePrompt(
      documentText: cleanText,
      mode: mode,
      expectedLanguages: expectedLanguages,
      referenceFileNames: referenceFileNames,
      extraInstructions: extraInstructions,
    );

    final parts = <Map<String, dynamic>>[
      {'text': prompt},
      for (final bytes in referencePdfBytesList)
        {
          'inline_data': {
            'mime_type': 'application/pdf',
            'data': base64Encode(bytes),
          },
        },
    ];

    final rawMarkdown = await _callGeminiPartsText(
      apiKey: apiKey,
      modelId: modelId,
      parts: parts,
      timeout: const Duration(seconds: 180),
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
          'HTTP ${response.statusCode}',
          code: 'http_${response.statusCode}',
        );
        continue;
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AppFailure(
          'تعذر إتمام الطلب (HTTP ${response.statusCode}).',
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

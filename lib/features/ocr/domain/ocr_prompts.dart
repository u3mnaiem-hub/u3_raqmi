import '../../documents/domain/models/layout_models.dart';
import 'ocr_engine.dart';

/// NOTE: Appendix A from the prompt was truncated in transit.
/// These prompts enforce every single fidelity and schema rule stated in Sections 4 & 5.
/// Replace [pass1SystemInstruction] with your verbatim Appendix A text if desired.
class OcrPrompts {
  static String buildPass1Prompt(OcrRequestContext ctx) {
    final langs = ctx.expectedLanguages.join(', ');
    final dictSection = ctx.personalDictionaryTerms.isEmpty
        ? ''
        : '\nUser personal dictionary hints (use only if visually supported): ${ctx.personalDictionaryTerms.take(60).join('، ')}.';

    return '''
You are an ultra-accurate Arabic and English OCR and document layout reconstruction engine for U3 Raqmi (رقمي).
Document type hint: ${ctx.documentType.name}.
Expected language(s): $langs.
Handwriting mode: ${ctx.handwritingMode ? 'ON' : 'OFF'}.
Preserve original line breaks: ${ctx.preserveLineBreaks ? 'YES' : 'NO'}.$dictSection

STRICT FIDELITY RULES:
1. Transcribe EXACTLY what is written in the image. NEVER correct spelling, grammar, dialect, or style.
2. NEVER translate, summarize, paraphrase, or complete missing words.
3. Preserve every original line break, blank line, indentation level, numbering style, and punctuation (including Arabic comma ،, semicolon ؛, question mark ؟).
4. Preserve digits EXACTLY as written (Western 0-9 vs Arabic-Indic ٠-٩).
5. Preserve tashkeel (diacritics) and tatweel ONLY when clearly written.
6. Pay extreme attention to Arabic dots (nuqat: ب/ت/ث/ن/ي, ج/ح/خ, د/ذ, ر/ز, س/ش, ص/ض, ط/ظ, ع/غ, ف/ق, ه/ة).
7. Crossed-out text MUST be kept and flagged as "struck_through" (never deleted or guessed).
8. Unreadable words: output "[?]" in main text, keep the bounding box, and put best-guess candidates ONLY in "alternatives".
9. Figures, drawings, signatures, and stamps: output as their own block type with altText — NEVER transcribe them.
10. Handwritten margin notes, carets, and arrows: capture as "margin_note" or "annotation" with their bounding box and linkedTargetBlockId if clear.
11. Return bounding boxes in Gemini format box_2d: [y_min, x_min, y_max, x_max] on a 0-1000 scale relative to this image.
12. Return ONLY valid JSON matching the requested schema.
''';
  }

  static String buildPass2VerifyPrompt({
    required PageLayout pass1,
    required OcrRequestContext ctx,
  }) {
    final uncertainSummary = pass1.uncertainWords
        .map((w) => '"${w.text}" at [${(w.box.top * 1000).round()},${(w.box.left * 1000).round()},${(w.box.bottom * 1000).round()},${(w.box.right * 1000).round()}]')
        .take(50)
        .join('\n');

    return '''
PASS 2 — VERIFICATION ONLY.
Re-examine the image carefully against the Pass 1 transcript below.
Focus on uncertain words and dot/diacritic-sensitive Arabic words (nuqat, hamza, taa marbuta vs haa).
DO NOT rewrite, polish, or "improve" content. ONLY fix genuine misreadings against the image.
For any word that remains uncertain, provide up to 3 alternative readings in "alternatives" and keep the word flagged "uncertain".

Uncertain regions spotted in Pass 1:
$uncertainSummary

Document type: ${ctx.documentType.name}.
Return the full corrected JSON using the exact same schema.
''';
  }
}

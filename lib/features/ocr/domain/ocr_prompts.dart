import 'dart:convert';

import '../../documents/domain/models/layout_models.dart';
import 'ocr_engine.dart';

/// Verbatim Appendix A (Pass 1) and Appendix B (Pass 2) OCR instructions
/// mirrored from prompts/ocr_v1.txt and prompts/verify_v1.txt, combined with
/// the explicit JSON schema required by [PageLayout.fromJson].
class OcrPrompts {
  static const String _appendixA = '''
You are a meticulous document transcription engine for Arabic and English, including handwriting. Your only job is to transcribe and describe the layout of the page image exactly as it appears.
Rules:
1. Transcribe exactly what is written. Do not correct spelling, grammar, dialect or style. Do not translate, summarize, complete, or add anything. Egyptian and other dialect spellings stay as written.
2. Read Arabic right-to-left and English left-to-right. For mixed lines, record the correct logical order of the text and mark each segment's language.
3. Keep every line break, indentation, list marker, numbering style, punctuation mark, and digit style (Western or Arabic-Indic) exactly as written. Keep diacritics only if they are actually written.
4. Pay close attention to dots (nuqat) and similar letter shapes (ب ت ث ن ي، ج ح خ، د ذ، ر ز، س ش، ص ض، ط ظ، ع غ، ف ق) and decide from context and stroke detail, but never replace a clearly written word with a different, more common word.
5. If a word is crossed out, include it and flag it as struck_through. If a word is unreadable, write [?] and give up to 3 candidate readings in alternatives. Never invent text.
6. Do not transcribe drawings, logos, stamps, or signatures; report them as figure/stamp/signature blocks with bounding boxes.
7. Return the page layout: blocks in correct reading order (right-to-left for Arabic pages), with type, bounding box, direction, alignment, indentation, relative font size, bold/underline, list structure, and table structure, following the provided JSON schema exactly. Bounding boxes are [y_min, x_min, y_max, x_max] on a 0-1000 scale relative to the image.
8. For every word, include a certainty value from 0 to 1 that honestly reflects how sure you are; use lower values for messy handwriting, smudges, or ambiguous letters.
9. Output only valid JSON matching the schema. No commentary.''';

  static const String _appendixB = '''
Here is the page image and a first-pass transcription. Re-read the image carefully. For each line, compare your first-pass text with what is actually written. Correct only genuine misreadings (wrong letter, wrong dots, merged or split words, missed words, missed lines, hallucinated words). Do not rewrite for style. Keep all formatting rules from the first pass. For any word still uncertain, keep your best reading in text and list up to 3 alternatives. Return the full corrected JSON in the same schema, plus a list of the changes you made.''';

  static const String _jsonSchemaSpec = '''
REQUIRED JSON FORMAT (return a single JSON object with these exact keys):
{
  "readingDirection": "rtl" | "ltr",
  "columnsCount": 1,
  "hasRuledLines": false,
  "hasGrid": false,
  "blocks": [
    {
      "id": "blk_1",
      "type": "heading" | "paragraph" | "list_item" | "table" | "signature" | "stamp" | "figure" | "drawing" | "header" | "footer" | "page_number" | "margin_note" | "annotation",
      "box_2d": [y_min, x_min, y_max, x_max],
      "direction": "rtl" | "ltr",
      "alignment": "right" | "left" | "center" | "justify",
      "fontSizeClass": "small" | "normal" | "large" | "title",
      "relativeSizeRatio": 1.0,
      "lines": [
        {
          "text": "exact transcribed line text",
          "box_2d": [y_min, x_min, y_max, x_max],
          "direction": "rtl" | "ltr",
          "words": [
            {
              "text": "word",
              "box_2d": [y_min, x_min, y_max, x_max],
              "confidence": 0.95,
              "alternatives": [],
              "flags": []
            }
          ]
        }
      ]
    }
  ]
}
For "table" blocks also include:
"tableData": {"rows": 2, "columns": 2, "hasBorders": true, "columnDirection": "rtl", "cells": [{"row": 0, "col": 0, "text": "..."}]}
All box_2d values MUST be integers on a 0 to 1000 scale: [y_min, x_min, y_max, x_max].
''';

  /// Gemini Rich Markdown Prompt (single page) — matches Gemini App's exact
  /// transcription accuracy & visual hierarchy without wasting tokens on JSON boxes!
  static String buildRichMarkdownPrompt(OcrRequestContext ctx) {
    final langs = ctx.expectedLanguages.join(', ');
    final dictSection = ctx.personalDictionaryTerms.isEmpty
        ? ''
        : '\nUser personal dictionary hints (use only if visually supported): ${ctx.personalDictionaryTerms.take(60).join('، ')}.';

    final headingRule = ctx.allowHeadingRewrite
        ? '''
HEADING ENHANCEMENT MODE (ENABLED):
- You MAY polish, clarify, and reorganize main/section/question headings (`#`, `##`, `###`) so they read cleanly and professionally like the flagship Gemini document converter (e.g. turning messy handwritten question headers into crisp titled headings).
- Keep ALL body text, answers, numbers, and factual details 100% faithful to the original — NEVER invent answers or omit content.'''
        : '''
HEADING ENHANCEMENT MODE (OFF — STRICT VERBATIM):
- Keep ALL headings and titles strictly verbatim exactly as written on the page. Do NOT reword, rename, or reorganize headings.''';

    return '''
You are an expert Arabic and English document transcription and formatting engine (including messy handwriting, Ruq'ah, Naskh, and printed text).
Your #1 goal is MAXIMUM TRANSCRIPTION ACCURACY + CLEAN VISUAL FORMATTING just like the flagship Gemini document converter.

STRICT ACCURACY RULES:
1. Transcribe EVERY word accurately as written. NEVER invent body text, summarize, translate, or skip lines. Keep Egyptian and regional dialect spellings as written.
2. Pay extreme attention to Arabic dots (nuqat: ب/ت/ث/ن/ي، ج/ح/خ، د/ذ، ر/ز، س/ش، ص/ض، ط/ظ، ع/غ، ف/ق، ه/ة) and numbers (preserve Western 0-9 vs Arabic-Indic ٠-٩ as written).
3. Crossed-out words: wrap in ~~word~~. Truly unreadable words: write [?].
4. Do NOT describe drawings/stamps/signatures as body text.

$headingRule

CLEAN RICH MARKDOWN FORMATTING RULES:
- Use `# Main Title` for the primary document title.
- Use `## Section Heading` for major section headings / numbered titles.
- Use `### Sub-heading` for smaller sub-headings.
- Use `**bold text**` for bold words, key labels (e.g. **أولاً:**, **المادة (1):**), or emphasized terms inside paragraphs.
- Use Markdown tables (`| col1 | col2 |` with `| --- | --- |`) for ANY tabular data.
- Use `- item` for bulleted lists and `1. item` for numbered lists.
- Use `> note` for important callouts, boxed notices, or margin notes.
- Expected language(s): $langs | Document type: ${ctx.documentType.name}.$dictSection

Output ONLY the clean formatted Markdown directly with no preamble or commentary.
''';
  }

  /// Gemini Rich Markdown Prompt for an ENTIRE multi-page PDF in ONE request!
  static String buildRichMarkdownPdfPrompt(
    OcrRequestContext ctx, {
    int? expectedPageCount,
  }) {
    final countNote = (expectedPageCount != null && expectedPageCount > 1)
        ? '- This PDF contains EXACTLY $expectedPageCount pages. You MUST transcribe ALL $expectedPageCount pages completely from Page 1 through Page $expectedPageCount without stopping after page 1.\n'
        : '';
    return '''
${buildRichMarkdownPrompt(ctx)}

MULTI-PAGE PDF RULE (CRITICAL):
$countNote- Transcribe ALL pages in exact order from page 1 to the last page without omitting anything.
- Insert the exact marker `[[PAGE_BREAK]]` on its own line between consecutive PDF pages.
''';
  }

  static String buildPass1Prompt(OcrRequestContext ctx) {
    final langs = ctx.expectedLanguages.join(', ');
    final dictSection = ctx.personalDictionaryTerms.isEmpty
        ? ''
        : '\nUser personal dictionary hints (use only if visually supported): ${ctx.personalDictionaryTerms.take(60).join('، ')}.';

    return '''
$_appendixA

Context hints:
- Document type: ${ctx.documentType.name}
- Expected language(s): $langs
- Handwriting mode: ${ctx.handwritingMode ? 'ON' : 'OFF'}
- Preserve original line breaks: ${ctx.preserveLineBreaks ? 'YES' : 'NO'}$dictSection

$_jsonSchemaSpec
''';
  }

  static String buildMultiPagePdfPrompt(OcrRequestContext ctx) {
    final langs = ctx.expectedLanguages.join(', ');
    final dictSection = ctx.personalDictionaryTerms.isEmpty
        ? ''
        : '\nUser personal dictionary hints (use only if visually supported): ${ctx.personalDictionaryTerms.take(60).join('، ')}.';

    return '''
$_appendixA

You are receiving a COMPLETE multi-page PDF document in a single request.
Transcribe EVERY page in order from page 1 to the last page accurately without skipping any page.
Identify headings cleanly as type "heading" so the app can color and underline them, and identify tables as type "table".

Context hints:
- Document type: ${ctx.documentType.name}
- Expected language(s): $langs
- Handwriting mode: ${ctx.handwritingMode ? 'ON' : 'OFF'}
- Preserve original line breaks: ${ctx.preserveLineBreaks ? 'YES' : 'NO'}$dictSection

Return a SINGLE JSON object with a "pages" array (one object per PDF page, in exact page order):
{
  "pages": [
    {
      "readingDirection": "rtl" | "ltr",
      "columnsCount": 1,
      "blocks": [
        {
          "id": "blk_1",
          "type": "heading" | "paragraph" | "list_item" | "table" | "signature" | "stamp" | "figure" | "drawing" | "header" | "footer" | "page_number" | "margin_note" | "annotation",
          "box_2d": [y_min, x_min, y_max, x_max],
          "direction": "rtl" | "ltr",
          "alignment": "right" | "left" | "center" | "justify",
          "fontSizeClass": "small" | "normal" | "large" | "title",
          "lines": [
            {
              "text": "exact transcribed line text",
              "box_2d": [y_min, x_min, y_max, x_max],
              "direction": "rtl" | "ltr"
            }
          ]
        }
      ]
    }
  ]
}
Output ONLY valid JSON with no markdown or commentary.
''';
  }

  static String buildPass2VerifyPrompt({
    required PageLayout pass1,
    required OcrRequestContext ctx,
  }) {
    final uncertainSummary = pass1.uncertainWords
        .map((w) =>
            '"${w.text}" at [${(w.box.top * 1000).round()},${(w.box.left * 1000).round()},${(w.box.bottom * 1000).round()},${(w.box.right * 1000).round()}]')
        .take(40)
        .join('\n');

    final pass1Compact = jsonEncode({
      'readingDirection': pass1.readingDirection,
      'blocks': pass1.blocks
          .map((b) => {
                'id': b.id,
                'type': b.type.name,
                'direction': b.direction,
                'lines': b.lines.map((l) => l.text).toList(),
              })
          .toList(),
    });

    return '''
$_appendixB

First-pass transcription:
$pass1Compact

Uncertain words to double-check:
$uncertainSummary

$_jsonSchemaSpec
''';
  }
}

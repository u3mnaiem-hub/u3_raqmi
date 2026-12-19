import 'dart:convert';

import '../../documents/domain/models/layout_models.dart';
import 'ocr_engine.dart';

/// Strict Arabic & English OCR prompts with explicit JSON schema so Gemini
/// always returns valid PageLayout JSON that parses cleanly without data loss.
class OcrPrompts {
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

  static String buildPass1Prompt(OcrRequestContext ctx) {
    final langs = ctx.expectedLanguages.join(', ');
    final dictSection = ctx.personalDictionaryTerms.isEmpty
        ? ''
        : '\nUser personal dictionary hints (use only if visually supported): ${ctx.personalDictionaryTerms.take(60).join('، ')}.';

    return '''
You are an ultra-accurate Arabic and English OCR and document layout reconstruction engine for u3 raqmi (رقمي).
Document type hint: ${ctx.documentType.name}.
Expected language(s): $langs.
Handwriting mode: ${ctx.handwritingMode ? 'ON' : 'OFF'}.
Preserve original line breaks: ${ctx.preserveLineBreaks ? 'YES' : 'NO'}.$dictSection

STRICT FIDELITY RULES:
1. Transcribe EXACTLY what is written in the image. NEVER correct spelling, grammar, dialect, or style.
2. NEVER translate, summarize, paraphrase, or complete missing words.
3. Preserve every original line break, blank line, indentation, numbering style, and punctuation (including Arabic comma ،, semicolon ؛, question mark ؟).
4. Preserve digits EXACTLY as written (Western 0-9 vs Arabic-Indic ٠-٩).
5. Preserve tashkeel (diacritics) and tatweel ONLY when clearly written.
6. Pay extreme attention to Arabic dots (nuqat: ب/ت/ث/ن/ي, ج/ح/خ, د/ذ, ر/ز, س/ش, ص/ض, ط/ظ, ع/غ, ف/ق, ه/ة).
7. Crossed-out text MUST be kept and flagged as "struck_through" in flags.
8. Unreadable words: output "[?]" in text, keep box_2d, and put best guesses ONLY in "alternatives".
9. Figures, drawings, signatures, and stamps: output as their own block type with altText — NEVER transcribe them.
10. Handwritten margin notes, carets, and arrows: capture as "margin_note" or "annotation".

$_jsonSchemaSpec
Return ONLY valid JSON with no markdown or extra commentary.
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
PASS 2 — VERIFICATION ONLY.
Re-examine the image carefully against the Pass 1 transcript below.
Check dot/diacritic-sensitive Arabic words (nuqat, hamza, taa marbuta vs haa) and uncertain regions.
DO NOT rewrite, polish, or "improve" content. ONLY fix genuine misreadings against the image.
For any word still uncertain, include up to 3 alternatives in "alternatives" and flag as "uncertain".

Pass 1 transcript:
$pass1Compact

Uncertain words to re-check:
$uncertainSummary

$_jsonSchemaSpec
Return ONLY valid JSON with no markdown or extra commentary.
''';
  }
}

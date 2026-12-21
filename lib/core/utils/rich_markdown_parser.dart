import '../../features/documents/domain/models/layout_models.dart';
import 'bidi_utils.dart';
import 'box_converter.dart';

class InlineStyledSpan {
  const InlineStyledSpan({
    required this.text,
    this.isBold = false,
    this.isStrike = false,
  });

  final String text;
  final bool isBold;
  final bool isStrike;
}

/// Parses Gemini's clean Rich Markdown output (`# H1`, `## H2`, `### H3`,
/// `**bold**`, `~~strike~~`, `| tables |`, `- / 1. lists`, `> callouts`,
/// and `[[PAGE_BREAK]]`) into structured [PageLayout]s with ZERO JSON fragility.
class RichMarkdownParser {
  static final RegExp _inlineTokenRe = RegExp(r'\*\*(.+?)\*\*|~~(.+?)~~');
  static final RegExp _orderedListRe = RegExp(r'^([0-9\u0660-\u0669]+[\.\-\)])\s+(.*)$');
  static final RegExp _bulletListRe = RegExp(r'^[\-\*\•\▪]\s+(.*)$');
  static final RegExp _tableSepRe = RegExp(r'^\s*\|?[\s:\-\|]+\|?\s*$');

  /// Splits a line containing `**bold**` and `~~strike~~` into clean inline spans.
  static List<InlineStyledSpan> parseInlineSpans(String input) {
    if (input.isEmpty) return const [];
    final spans = <InlineStyledSpan>[];
    int cursor = 0;

    for (final m in _inlineTokenRe.allMatches(input)) {
      if (m.start > cursor) {
        spans.add(InlineStyledSpan(text: input.substring(cursor, m.start)));
      }
      if (m.group(1) != null) {
        spans.add(InlineStyledSpan(text: m.group(1)!, isBold: true));
      } else if (m.group(2) != null) {
        spans.add(InlineStyledSpan(text: m.group(2)!, isStrike: true));
      }
      cursor = m.end;
    }
    if (cursor < input.length) {
      spans.add(InlineStyledSpan(text: input.substring(cursor)));
    }
    return spans.isEmpty ? [InlineStyledSpan(text: input)] : spans;
  }

  /// Strips `**` and `~~` markers for plain-text search / copy contexts.
  static String stripInlineMarkers(String input) {
    return parseInlineSpans(input).map((s) => s.text).join();
  }

  /// Parses a multi-page Gemini Rich Markdown response (separated by `[[PAGE_BREAK]]`)
  /// into one [PageLayout] per page.
  static List<PageLayout> parseMultiPage(
    String markdown, {
    String engineUsed = 'gemini-rich-md',
  }) {
    final cleaned = _stripOuterCodeFence(markdown);
    final rawPages = cleaned
        .split(RegExp(r'\[\[PAGE_BREAK\]\]|\n\s*---PAGE---\s*\n', caseSensitive: false))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();

    if (rawPages.isEmpty) return const [];
    return rawPages
        .map((p) => parseSinglePage(p, engineUsed: engineUsed))
        .toList();
  }

  /// Parses a single page of Rich Markdown into a structured [PageLayout].
  static PageLayout parseSinglePage(
    String markdown, {
    String engineUsed = 'gemini-rich-md',
  }) {
    final cleaned = _stripOuterCodeFence(markdown).replaceAll('\r\n', '\n').trim();
    if (cleaned.isEmpty) {
      return PageLayout(
        widthPx: 2480,
        heightPx: 3508,
        readingDirection: 'rtl',
        blocks: const [],
        overallConfidence: 0.0,
        engineUsed: engineUsed,
      );
    }

    final rawLines = cleaned.split('\n');
    final rawBlocks = <_ParsedDraft>[];
    int i = 0;

    while (i < rawLines.length) {
      final line = rawLines[i].trimRight();
      final trimmed = line.trim();

      if (trimmed.isEmpty || trimmed == '---' || trimmed == '***') {
        i++;
        continue;
      }

      // 1. Headings: #, ##, ###
      if (trimmed.startsWith('### ')) {
        rawBlocks.add(
          _ParsedDraft.heading(
            trimmed.substring(4).trim(),
            FontSizeClass.normal,
            1.12,
          ),
        );
        i++;
        continue;
      }
      if (trimmed.startsWith('## ')) {
        rawBlocks.add(
          _ParsedDraft.heading(
            trimmed.substring(3).trim(),
            FontSizeClass.large,
            1.30,
          ),
        );
        i++;
        continue;
      }
      if (trimmed.startsWith('# ')) {
        rawBlocks.add(
          _ParsedDraft.heading(
            trimmed.substring(2).trim(),
            FontSizeClass.title,
            1.55,
          ),
        );
        i++;
        continue;
      }

      // 2. Markdown Table (contiguous lines containing '|')
      if (trimmed.contains('|') &&
          i + 1 < rawLines.length &&
          _tableSepRe.hasMatch(rawLines[i + 1].trim())) {
        final tableLines = <String>[trimmed];
        i += 2; // skip header & separator row
        while (i < rawLines.length && rawLines[i].trim().contains('|')) {
          final rowLine = rawLines[i].trim();
          if (!_tableSepRe.hasMatch(rowLine)) {
            tableLines.add(rowLine);
          }
          i++;
        }
        final tableData = _parseTable(tableLines);
        if (tableData != null) {
          rawBlocks.add(_ParsedDraft.table(tableData));
          continue;
        }
      }

      // 3. Callout / Blockquote (`> ...`)
      if (trimmed.startsWith('>')) {
        final quoteLines = <String>[];
        while (i < rawLines.length && rawLines[i].trim().startsWith('>')) {
          quoteLines.add(
            rawLines[i].trim().replaceFirst(RegExp(r'^>\s?'), '').trim(),
          );
          i++;
        }
        rawBlocks.add(_ParsedDraft.callout(quoteLines));
        continue;
      }

      // 4. Bullet list item
      final bulletMatch = _bulletListRe.firstMatch(trimmed);
      if (bulletMatch != null) {
        rawBlocks.add(
          _ParsedDraft.listItem(
            bulletMatch.group(1)!.trim(),
            const ListInfo(markerType: ListMarkerType.bullet, markerText: '•'),
          ),
        );
        i++;
        continue;
      }

      // 5. Ordered list item (1. / ١.)
      final orderedMatch = _orderedListRe.firstMatch(trimmed);
      if (orderedMatch != null) {
        final marker = orderedMatch.group(1)!;
        final isArabicIndic = BidiUtils.containsArabicIndicDigits(marker);
        rawBlocks.add(
          _ParsedDraft.listItem(
            orderedMatch.group(2)!.trim(),
            ListInfo(
              markerType: isArabicIndic
                  ? ListMarkerType.arabicIndicNumber
                  : ListMarkerType.number,
              markerText: marker,
            ),
          ),
        );
        i++;
        continue;
      }

      // 6. Regular paragraph (collect contiguous non-structural lines)
      final paraLines = <String>[trimmed];
      i++;
      while (i < rawLines.length) {
        final next = rawLines[i].trim();
        if (next.isEmpty ||
            next == '---' ||
            next.startsWith('#') ||
            next.startsWith('>') ||
            _bulletListRe.hasMatch(next) ||
            _orderedListRe.hasMatch(next) ||
            (next.contains('|') &&
                i + 1 < rawLines.length &&
                _tableSepRe.hasMatch(rawLines[i + 1].trim()))) {
          break;
        }
        paraLines.add(next);
        i++;
      }
      rawBlocks.add(_ParsedDraft.paragraph(paraLines));
    }

    final blocks = <OcrBlock>[];
    final total = rawBlocks.isEmpty ? 1 : rawBlocks.length;
    for (var idx = 0; idx < rawBlocks.length; idx++) {
      final d = rawBlocks[idx];
      final top = (0.04 + (idx / total) * 0.90).clamp(0.0, 0.98);
      final bottom =
          (0.04 + ((idx + 1) / total) * 0.90).clamp(top + 0.01, 0.99);
      final box = NormalizedBox(left: 0.05, top: top, right: 0.95, bottom: bottom);
      blocks.add(d.toOcrBlock(id: 'md_blk_$idx', box: box));
    }

    return PageLayout(
      widthPx: 2480,
      heightPx: 3508,
      readingDirection: BidiUtils.inferDirection(stripInlineMarkers(cleaned)),
      blocks: blocks,
      overallConfidence: blocks.isEmpty ? 0.0 : 0.96,
      engineUsed: engineUsed,
    );
  }

  static TableData? _parseTable(List<String> lines) {
    final parsedRows = <List<String>>[];
    int maxCols = 0;
    for (final line in lines) {
      var trimmed = line.trim();
      if (trimmed.startsWith('|')) trimmed = trimmed.substring(1);
      if (trimmed.endsWith('|')) {
        trimmed = trimmed.substring(0, trimmed.length - 1);
      }
      final cells = trimmed.split('|').map((c) => c.trim()).toList();
      if (cells.isNotEmpty) {
        parsedRows.add(cells);
        if (cells.length > maxCols) maxCols = cells.length;
      }
    }
    if (parsedRows.isEmpty || maxCols == 0) return null;

    final allText = parsedRows.expand((r) => r).join(' ');
    final dir = BidiUtils.inferDirection(allText);
    final cells = <TableCellData>[];
    for (var r = 0; r < parsedRows.length; r++) {
      for (var c = 0; c < maxCols; c++) {
        final text = c < parsedRows[r].length ? parsedRows[r][c] : '';
        cells.add(
          TableCellData(
            row: r,
            col: c,
            text: stripInlineMarkers(text),
            direction: BidiUtils.inferDirection(text, fallback: dir),
          ),
        );
      }
    }
    return TableData(
      rows: parsedRows.length,
      columns: maxCols,
      cells: cells,
      hasBorders: true,
      columnDirection: dir,
    );
  }

  static String _stripOuterCodeFence(String raw) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      text = text
          .replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '')
          .replaceFirst(RegExp(r'\s*```$'), '')
          .trim();
    }
    return text;
  }
}

class _ParsedDraft {
  _ParsedDraft({
    required this.type,
    required this.lines,
    this.fontSizeClass = FontSizeClass.normal,
    this.relativeSizeRatio = 1.0,
    this.listInfo,
    this.tableData,
  });

  factory _ParsedDraft.heading(
    String text,
    FontSizeClass sizeClass,
    double ratio,
  ) =>
      _ParsedDraft(
        type: BlockType.heading,
        lines: [text],
        fontSizeClass: sizeClass,
        relativeSizeRatio: ratio,
      );

  factory _ParsedDraft.paragraph(List<String> lines) =>
      _ParsedDraft(type: BlockType.paragraph, lines: lines);

  factory _ParsedDraft.callout(List<String> lines) =>
      _ParsedDraft(type: BlockType.annotation, lines: lines);

  factory _ParsedDraft.listItem(String text, ListInfo info) => _ParsedDraft(
        type: BlockType.listItem,
        lines: [text],
        listInfo: info,
      );

  factory _ParsedDraft.table(TableData data) => _ParsedDraft(
        type: BlockType.table,
        lines: const [],
        tableData: data,
      );

  final BlockType type;
  final List<String> lines;
  final FontSizeClass fontSizeClass;
  final double relativeSizeRatio;
  final ListInfo? listInfo;
  final TableData? tableData;

  OcrBlock toOcrBlock({required String id, required NormalizedBox box}) {
    if (type == BlockType.table && tableData != null) {
      return OcrBlock(
        id: id,
        type: BlockType.table,
        box: box,
        direction: tableData!.columnDirection,
        tableData: tableData,
      );
    }

    final joined = lines.join(' ');
    final dir = BidiUtils.inferDirection(
      RichMarkdownParser.stripInlineMarkers(joined),
    );
    final align = (type == BlockType.heading &&
            fontSizeClass == FontSizeClass.title)
        ? TextAlignment.center
        : (dir == 'rtl' ? TextAlignment.right : TextAlignment.left);

    final ocrLines = <OcrLine>[];
    final count = lines.isEmpty ? 1 : lines.length;
    for (var i = 0; i < lines.length; i++) {
      final lTop = box.top + (i / count) * box.height;
      final lBot = box.top + ((i + 1) / count) * box.height;
      final lineDir = BidiUtils.inferDirection(
        RichMarkdownParser.stripInlineMarkers(lines[i]),
        fallback: dir,
      );
      ocrLines.add(
        OcrLine(
          text: lines[i],
          box: NormalizedBox(
            left: box.left,
            top: lTop,
            right: box.right,
            bottom: lBot,
          ),
          direction: lineDir,
        ),
      );
    }

    return OcrBlock(
      id: id,
      type: type,
      box: box,
      direction: dir,
      alignment: align,
      fontSizeClass: fontSizeClass,
      relativeSizeRatio: relativeSizeRatio,
      listInfo: listInfo,
      lines: ocrLines,
    );
  }
}

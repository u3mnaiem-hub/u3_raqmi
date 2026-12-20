import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';

import '../../../core/utils/bidi_utils.dart';
import '../../documents/domain/models/layout_models.dart';
import '../domain/export_options.dart';

/// Full offline Dart DOCX generator with solid OOXML RTL/bidi support:
/// `w:bidi`, `w:rtl`, `w:szCs`, `w:bCs`, `w:strike`, `w:u`, `w:color`, `w:lang`,
/// RTL tables (`w:bidiVisual`), Exact-position frames (`w:framePr`),
/// optional page borders (`w:pgBorders`), auto page numbers, paragraph bullets/numbers,
/// optional date/time footer, and mandatory "U3M degitizer app" page footer.
class DartDocxFallback {
  // Standard A4 size in OOXML twips (210mm x 297mm)
  static const int _a4WidthTwips = 11906;
  static const int _a4HeightTwips = 16838;

  static final RegExp _sentenceEndRe = RegExp(r'[.!؟?։:؛]\s*$');

  /// Merges consecutive body paragraph blocks when a sentence was visually split
  /// across blocks on a narrower source page so A4 width is utilized cleanly.
  List<OcrBlock> _reflowBlocksForA4(List<OcrBlock> blocks) {
    final result = <OcrBlock>[];
    for (final block in blocks) {
      if (block.type == BlockType.paragraph &&
          result.isNotEmpty &&
          result.last.type == BlockType.paragraph &&
          result.last.direction == block.direction) {
        final prevText = _joinLinesCleanly(result.last.lines);
        final currText = _joinLinesCleanly(block.lines);
        if (prevText.isNotEmpty &&
            currText.isNotEmpty &&
            !_sentenceEndRe.hasMatch(prevText)) {
          final mergedText = '$prevText $currText';
          result[result.length - 1] = result.last.copyWith(
            lines: [
              OcrLine(
                text: mergedText,
                box: result.last.box,
                direction: result.last.direction,
              ),
            ],
          );
          continue;
        }
      }
      result.add(block);
    }
    return result;
  }

  String _joinLinesCleanly(List<OcrLine> lines) {
    final raw = lines
        .map((l) => l.text.trim())
        .where((t) => t.isNotEmpty)
        .join(' ');
    return raw.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  Uint8List generateMinimalDocx({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) {
    final archive = Archive();

    final hasExistingPageNumbers = pages.any(
      (p) => p.blocks.any((b) => b.type == BlockType.pageNumber),
    );

    archive.addFile(_xmlFile('[Content_Types].xml', _contentTypesXml));
    archive.addFile(_xmlFile('_rels/.rels', _rootRelsXml));
    archive.addFile(_xmlFile('word/_rels/document.xml.rels', _documentRelsXml));
    archive.addFile(
      _xmlFile(
        'word/footer1.xml',
        _buildFooterXml(
          options: options,
          includeAutoPageNumber:
              options.formatting.autoNumberPages && !hasExistingPageNumbers,
        ),
      ),
    );
    archive.addFile(
      _xmlFile(
        'word/document.xml',
        _buildDocumentXml(pages: pages, options: options),
      ),
    );

    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded ?? const []);
  }

  ArchiveFile _xmlFile(String path, String xml) {
    final bytes = utf8.encode(xml);
    return ArchiveFile(path, bytes.length, bytes);
  }

  String _buildFooterXml({
    required ExportOptions options,
    required bool includeAutoPageNumber,
  }) {
    final sb = StringBuffer();
    final nowStr = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());
    final font = _esc(options.arabicFontFamily);

    // Build footer runs: mandatory "U3M degitizer app" + optional date/time + optional PAGE field
    sb.write('<w:p><w:pPr><w:jc w:val="center"/></w:pPr>');

    // Mandatory app signature in small font (8pt = 16 half-points)
    sb.write(
      '<w:r><w:rPr>'
      '<w:rFonts w:ascii="$font" w:hAnsi="$font" w:cs="$font"/>'
      '<w:color w:val="666666"/>'
      '<w:sz w:val="16"/><w:szCs w:val="16"/>'
      '</w:rPr>'
      '<w:t xml:space="preserve">${_esc(ExportFormattingOptions.mandatoryFooterText)}</w:t></w:r>',
    );

    if (options.formatting.includeDateTimeFooter) {
      sb.write(
        '<w:r><w:rPr>'
        '<w:rFonts w:ascii="$font" w:hAnsi="$font" w:cs="$font"/>'
        '<w:color w:val="666666"/>'
        '<w:sz w:val="16"/><w:szCs w:val="16"/>'
        '</w:rPr>'
        '<w:t xml:space="preserve">  |  $nowStr</w:t></w:r>',
      );
    }

    if (includeAutoPageNumber) {
      sb.write(
        '<w:r><w:rPr>'
        '<w:rFonts w:ascii="$font" w:hAnsi="$font" w:cs="$font"/>'
        '<w:color w:val="666666"/>'
        '<w:sz w:val="16"/><w:szCs w:val="16"/>'
        '</w:rPr>'
        '<w:t xml:space="preserve">  |  </w:t></w:r>'
        '<w:fldSimple w:instr="PAGE"/>',
      );
    }

    sb.write('</w:p>');

    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:ftr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  $sb
</w:ftr>''';
  }

  String _buildDocumentXml({
    required List<PageLayout> pages,
    required ExportOptions options,
  }) {
    final body = StringBuffer();
    final fmt = options.formatting;
    final smartA4 = fmt.smartReflowLayout;
    final isExact = !smartA4 && options.mode == ExportLayoutMode.exactPosition;
    // Always enforce standard A4 paper size for Word exports!
    const int pw = _a4WidthTwips;
    const int ph = _a4HeightTwips;

    int paragraphCounter = 0;

    for (var pi = 0; pi < pages.length; pi++) {
      final page = pages[pi];
      const int pageW = _a4WidthTwips;
      const int pageH = _a4HeightTwips;
      final effectiveBlocks =
          smartA4 ? _reflowBlocksForA4(page.blocks) : page.blocks;

      for (final block in effectiveBlocks) {
        if (block.type == BlockType.table && block.tableData != null) {
          body.write(_buildTableXml(block.tableData!, options));
          continue;
        }

        final isRtl = block.direction == 'rtl';
        final isHeading = block.type == BlockType.heading;
        final styleHeading = isHeading && fmt.styleHeadingsColorUnderline;

        final lineTexts = (smartA4 || !options.preserveLineBreaks)
            ? [_joinLinesCleanly(block.lines)]
            : block.lines.map((l) => l.text).toList();

        // In Smart A4 mode, justify multi-word body paragraphs to fill full A4 width
        final String jc;
        if (smartA4 &&
            block.type == BlockType.paragraph &&
            lineTexts.isNotEmpty &&
            lineTexts.first.length > 45) {
          jc = 'both';
        } else {
          jc = switch (block.alignment) {
            TextAlignment.center => 'center',
            TextAlignment.justify => 'both',
            TextAlignment.left => isRtl ? 'end' : 'start',
            TextAlignment.right => isRtl ? 'start' : 'end',
          };
        }
        final fontSizeHalfPt = switch (block.fontSizeClass) {
          FontSizeClass.title => 36,
          FontSizeClass.large => 28,
          FontSizeClass.small => 20,
          FontSizeClass.normal => isHeading ? 30 : 24,
        };

        // Optional paragraph numbering or bullets (only for body paragraphs)
        if (block.type == BlockType.paragraph &&
            lineTexts.isNotEmpty &&
            lineTexts.first.trim().isNotEmpty) {
          if (fmt.paragraphListStyle == ParagraphListStyle.numbered) {
            paragraphCounter++;
            lineTexts[0] = '$paragraphCounter. ${lineTexts[0]}';
          } else if (fmt.paragraphListStyle == ParagraphListStyle.bullets) {
            lineTexts[0] = '• ${lineTexts[0]}';
          }
        }

        if (isExact) {
          final x = (block.box.left * pageW).round().clamp(0, pageW);
          final y = (block.box.top * pageH).round().clamp(0, pageH);
          final w = ((block.box.right - block.box.left) * pageW)
              .round()
              .clamp(720, pageW);
          final h = ((block.box.bottom - block.box.top) * pageH)
              .round()
              .clamp(240, pageH);
          body.write('<w:p><w:pPr>');
          if (isRtl) body.write('<w:bidi/>');
          body.write('<w:jc w:val="$jc"/>');
          body.write(
            '<w:framePr w:w="$w" w:h="$h" w:hRule="atLeast" w:hAnchor="page" w:vAnchor="page" w:x="$x" w:y="$y"/>',
          );
          body.write('</w:pPr>');
          body.write(
            _buildRunsXml(
              lineTexts.join('\n'),
              block.direction,
              options,
              fontSizeHalfPt,
              isBold: isHeading,
              isStrike: false,
              isUnderline: styleHeading,
              hexColor: styleHeading ? '0F4C5C' : null,
            ),
          );
          body.write('</w:p>');
          continue;
        }

        for (var li = 0; li < lineTexts.length; li++) {
          final hasStrike = li < block.lines.length &&
              block.lines[li].words.any((w) => w.isStruckThrough);
          body.write('<w:p><w:pPr>');
          if (isRtl) body.write('<w:bidi/>');
          body.write('<w:jc w:val="$jc"/>');
          body.write(
            '<w:spacing w:before="${(block.spaceBeforePt * 20).round()}" w:after="${(block.spaceAfterPt * 20).round()}"/>',
          );
          body.write('</w:pPr>');
          body.write(
            _buildRunsXml(
              lineTexts[li],
              block.direction,
              options,
              fontSizeHalfPt,
              isBold: isHeading,
              isStrike: hasStrike,
              isUnderline: styleHeading,
              hexColor: styleHeading ? '0F4C5C' : null,
            ),
          );
          body.write('</w:p>');
        }
      }
      // In Smart A4 mode, let paragraphs flow naturally across A4 pages without
      // forcing premature page breaks when original pages were small/sparse.
      if (!smartA4 && pi < pages.length - 1) {
        body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
      }
    }

    final marginXml = isExact
        ? '<w:pgMar w:top="0" w:right="0" w:bottom="720" w:left="0" w:footer="360"/>'
        : '<w:pgMar w:top="900" w:right="900" w:bottom="900" w:left="900" w:footer="480"/>';

    final pageBorderXml = fmt.addPageBorder
        ? '<w:pgBorders w:offsetFrom="page">'
            '<w:top w:val="single" w:sz="12" w:space="24" w:color="0F4C5C"/>'
            '<w:left w:val="single" w:sz="12" w:space="24" w:color="0F4C5C"/>'
            '<w:bottom w:val="single" w:sz="12" w:space="24" w:color="0F4C5C"/>'
            '<w:right w:val="single" w:sz="12" w:space="24" w:color="0F4C5C"/>'
            '</w:pgBorders>'
        : '';

    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <w:body>$body<w:sectPr><w:footerReference w:type="default" r:id="rIdFooter1"/><w:pgSz w:w="$pw" w:h="$ph"/>$marginXml$pageBorderXml<w:bidi/></w:sectPr></w:body>
</w:document>''';
  }

  String _buildRunsXml(
    String text,
    String defaultDirection,
    ExportOptions options,
    int sizeHalfPt, {
    required bool isBold,
    required bool isStrike,
    bool isUnderline = false,
    String? hexColor,
  }) {
    final runs = BidiUtils.splitByScript(
      text,
      defaultDirection: defaultDirection,
      arabicLocale: options.arabicLocale,
    );
    final font = _esc(options.arabicFontFamily);
    final sb = StringBuffer();
    for (final r in runs) {
      sb.write('<w:r><w:rPr>');
      sb.write('<w:rFonts w:ascii="$font" w:hAnsi="$font" w:cs="$font"/>');
      sb.write('<w:sz w:val="$sizeHalfPt"/><w:szCs w:val="$sizeHalfPt"/>');
      if (isBold) sb.write('<w:b/><w:bCs/>');
      if (isUnderline) sb.write('<w:u w:val="single"/>');
      if (hexColor != null) sb.write('<w:color w:val="$hexColor"/>');
      if (isStrike) sb.write('<w:strike/>');
      if (r.isRtl) sb.write('<w:rtl/>');
      sb.write('<w:lang w:val="en-US" w:bidi="${options.arabicLocale}"/>');
      sb.write('</w:rPr><w:t xml:space="preserve">${_esc(r.text)}</w:t></w:r>');
    }
    return sb.toString();
  }

  String _buildTableXml(TableData table, ExportOptions options) {
    final grid = List.generate(
      table.rows,
      (_) => List.filled(table.columns, ''),
    );
    for (final c in table.cells) {
      if (c.row < table.rows && c.col < table.columns) {
        grid[c.row][c.col] = c.text;
      }
    }
    final isRtl = table.columnDirection == 'rtl';
    final sb = StringBuffer('<w:tbl><w:tblPr>');
    if (isRtl) sb.write('<w:bidiVisual/>');
    if (table.hasBorders) {
      sb.write(
        '<w:tblBorders>'
        '<w:top w:val="single" w:sz="4" w:color="666666"/>'
        '<w:left w:val="single" w:sz="4" w:color="666666"/>'
        '<w:bottom w:val="single" w:sz="4" w:color="666666"/>'
        '<w:right w:val="single" w:sz="4" w:color="666666"/>'
        '<w:insideH w:val="single" w:sz="4" w:color="999999"/>'
        '<w:insideV w:val="single" w:sz="4" w:color="999999"/>'
        '</w:tblBorders>',
      );
    }
    sb.write('</w:tblPr>');
    for (final row in grid) {
      sb.write('<w:tr>');
      for (final cellText in row) {
        sb.write('<w:tc><w:p><w:pPr>');
        if (isRtl) sb.write('<w:bidi/>');
        sb.write('</w:pPr>');
        sb.write(
          _buildRunsXml(
            cellText,
            table.columnDirection,
            options,
            22,
            isBold: false,
            isStrike: false,
          ),
        );
        sb.write('</w:p></w:tc>');
      }
      sb.write('</w:tr>');
    }
    sb.write('</w:tbl>');
    return sb.toString();
  }

  String _esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static const _contentTypesXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/>
</Types>''';

  static const _rootRelsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>''';

  static const _documentRelsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rIdFooter1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/>
</Relationships>''';
}

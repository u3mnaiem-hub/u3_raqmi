import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../../core/utils/bidi_utils.dart';
import '../../documents/domain/models/layout_models.dart';
import '../domain/export_options.dart';

/// Full offline Dart DOCX generator with solid OOXML RTL/bidi support:
/// `w:bidi`, `w:rtl`, `w:szCs`, `w:bCs`, `w:strike`, `w:lang`, `w:rFonts w:cs`,
/// RTL tables (`w:bidiVisual`), and Exact-position frames (`w:framePr`).
class DartDocxFallback {
  static const double _mmToTwips = 56.6929;

  Uint8List generateMinimalDocx({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) {
    final archive = Archive();

    archive.addFile(_xmlFile('[Content_Types].xml', _contentTypesXml));
    archive.addFile(_xmlFile('_rels/.rels', _rootRelsXml));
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

  String _buildDocumentXml({
    required List<PageLayout> pages,
    required ExportOptions options,
  }) {
    final body = StringBuffer();
    final isExact = options.mode == ExportLayoutMode.exactPosition;
    final firstPage = pages.isEmpty ? null : pages.first;
    final pw = ((firstPage?.physicalWidthMm ?? 210) * _mmToTwips).round();
    final ph = ((firstPage?.physicalHeightMm ?? 297) * _mmToTwips).round();

    for (var pi = 0; pi < pages.length; pi++) {
      final page = pages[pi];
      final pageW = (page.physicalWidthMm * _mmToTwips).round();
      final pageH = (page.physicalHeightMm * _mmToTwips).round();

      for (final block in page.blocks) {
        if (block.type == BlockType.table && block.tableData != null) {
          body.write(_buildTableXml(block.tableData!, options));
          continue;
        }

        final isRtl = block.direction == 'rtl';
        final jc = switch (block.alignment) {
          TextAlignment.center => 'center',
          TextAlignment.justify => 'both',
          TextAlignment.left => isRtl ? 'end' : 'start',
          TextAlignment.right => isRtl ? 'start' : 'end',
        };
        final fontSizeHalfPt = switch (block.fontSizeClass) {
          FontSizeClass.title => 36,
          FontSizeClass.large => 28,
          FontSizeClass.small => 20,
          FontSizeClass.normal => 24,
        };

        final lineTexts = options.preserveLineBreaks
            ? block.lines.map((l) => l.text).toList()
            : [block.lines.map((l) => l.text).join(' ')];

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
              isBold: block.type == BlockType.heading,
              isStrike: false,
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
              isBold: block.type == BlockType.heading,
              isStrike: hasStrike,
            ),
          );
          body.write('</w:p>');
        }
      }
      if (pi < pages.length - 1) {
        body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
      }
    }

    final marginXml = isExact
        ? '<w:pgMar w:top="0" w:right="0" w:bottom="0" w:left="0"/>'
        : '<w:pgMar w:top="1080" w:right="1080" w:bottom="1080" w:left="1080"/>';

    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>$body<w:sectPr><w:pgSz w:w="$pw" w:h="$ph"/>$marginXml<w:bidi/></w:sectPr></w:body>
</w:document>''';
  }

  String _buildRunsXml(
    String text,
    String defaultDirection,
    ExportOptions options,
    int sizeHalfPt, {
    required bool isBold,
    required bool isStrike,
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
</Types>''';

  static const _rootRelsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>''';
}

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';

import '../../documents/domain/models/layout_models.dart';
import '../domain/export_options.dart';

/// Pure-Dart offline Excel (.xlsx) OOXML generator using `package:archive`.
///
/// Features:
/// - Zero external Excel package dependency (fast, Flutter 3.24.5 CI safe)
/// - Full Arabic RTL worksheet layout (`rightToLeft="1"`) when content is RTL
/// - Converts structured OCR tables (`BlockType.table`) and Markdown table lines
///   directly into real Excel columns & rows
/// - Smart cell typing (numbers stored as numeric cells; leading-zero codes
///   and text stored safely as `inlineStr`)
/// - Styled title/heading, table header, body, and mandatory footer rows
/// - Auto column widths & print footer (`U3 Degitizer`)
class ExcelExportService {
  Future<File> exportXlsx({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) async {
    final bytes = generateXlsxBytes(
      documentTitle: documentTitle,
      pages: pages,
      options: options,
    );

    Directory dir;
    try {
      final ext = await getExternalStorageDirectory();
      dir = ext ?? await getApplicationDocumentsDirectory();
    } catch (_) {
      dir = await getApplicationDocumentsDirectory();
    }
    final outDir = Directory('${dir.path}/U3_Degitizer_Exports');
    if (!outDir.existsSync()) {
      await outDir.create(recursive: true);
    }
    final safeName =
        documentTitle.replaceAll(RegExp(r'[^\w\u0600-\u06FF-]+'), '_');
    final file = File(
      '${outDir.path}/${safeName}_${DateTime.now().millisecondsSinceEpoch}.xlsx',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Exposed for unit testing without filesystem I/O.
  Uint8List generateXlsxBytes({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) {
    final fmt = options.formatting;
    final headerFillHex =
        _normalizeHex(fmt.template.tableHeaderBgHex, fallback: 'E6F2F5');
    final headingColorHex =
        _normalizeHex(fmt.headingColorHex, fallback: '0F4C5C');
    final fontName = fmt.arabicFontFamily.trim().isEmpty
        ? 'Arial'
        : fmt.arabicFontFamily.trim();
    final bodyFontPt = fmt.bodyFontSizePt.clamp(8.0, 20.0);

    final effectivePages = pages.isEmpty
        ? const [
            PageLayout(
              widthPx: 1000,
              heightPx: 1414,
              readingDirection: 'rtl',
            ),
          ]
        : pages;

    final keepBreaks = !fmt.smartReflowLayout && options.preserveLineBreaks;
    final archive = Archive();

    final sheetEntries = <_SheetEntry>[];
    for (var i = 0; i < effectivePages.length; i++) {
      final page = effectivePages[i];
      final rawName = effectivePages.length == 1
          ? _sanitizeSheetName(documentTitle.isEmpty ? 'صفحة 1' : documentTitle)
          : _sanitizeSheetName('صفحة ${i + 1}');
      final uniqueName = _ensureUniqueName(
        rawName,
        sheetEntries.map((e) => e.name).toSet(),
      );
      final isRtl = _pageIsRtl(page);
      final sheetXml = _buildSheetXml(
        page: page,
        keepBreaks: keepBreaks,
        isRtl: isRtl,
      );
      sheetEntries.add(
        _SheetEntry(index: i + 1, name: uniqueName, xml: sheetXml),
      );
    }

    _addXml(archive, '[Content_Types].xml', _buildContentTypesXml(sheetEntries));
    _addXml(archive, '_rels/.rels', _buildRootRelsXml());
    _addXml(archive, 'xl/workbook.xml', _buildWorkbookXml(sheetEntries));
    _addXml(
      archive,
      'xl/_rels/workbook.xml.rels',
      _buildWorkbookRelsXml(sheetEntries),
    );
    _addXml(
      archive,
      'xl/styles.xml',
      _buildStylesXml(
        fontName: fontName,
        bodyFontPt: bodyFontPt,
        headerFillHex: headerFillHex,
        headingColorHex: headingColorHex,
      ),
    );

    for (final s in sheetEntries) {
      _addXml(archive, 'xl/worksheets/sheet${s.index}.xml', s.xml);
    }

    final encoded = ZipEncoder().encode(archive);
    if (encoded == null) {
      throw StateError('Failed to encode .xlsx archive');
    }
    return Uint8List.fromList(encoded);
  }

  void _addXml(Archive archive, String path, String xml) {
    final data = utf8.encode(xml);
    archive.addFile(ArchiveFile(path, data.length, data));
  }

  bool _pageIsRtl(PageLayout page) {
    var arabicCount = 0;
    var latinCount = 0;
    final arRe = RegExp(r'[\u0600-\u06FF]');
    final latRe = RegExp(r'[A-Za-z]');
    for (final block in page.blocks) {
      final text = block.plainText(preserveLineBreaks: true);
      arabicCount += arRe.allMatches(text).length;
      latinCount += latRe.allMatches(text).length;
      if (arabicCount + latinCount > 400) break;
    }
    return arabicCount >= latinCount;
  }

  String _buildSheetXml({
    required PageLayout page,
    required bool keepBreaks,
    required bool isRtl,
  }) {
    final rows = <_ExcelRow>[];
    var maxCols = 1;

    for (final block in page.blocks) {
      if (block.isVisualRegion) continue;

      if (block.type == BlockType.table && block.tableData != null) {
        final t = block.tableData!;
        final colCount = math.max(1, t.columns);
        final rowCount = math.max(1, t.rows);
        final grid = List.generate(
          rowCount,
          (_) => List.filled(colCount, ''),
        );
        for (final cell in t.cells) {
          if (cell.row >= 0 &&
              cell.row < rowCount &&
              cell.col >= 0 &&
              cell.col < colCount) {
            grid[cell.row][cell.col] = cell.text.trim();
          }
        }
        maxCols = math.max(maxCols, colCount);
        for (var r = 0; r < grid.length; r++) {
          final isHeader = r == 0;
          rows.add(
            _ExcelRow(
              cells: grid[r],
              styleId: isHeader ? _StyleIds.tableHeader : _StyleIds.tableCell,
              isTable: true,
            ),
          );
        }
        rows.add(const _ExcelRow(cells: [], styleId: _StyleIds.normal));
        continue;
      }

      final text = block.plainText(preserveLineBreaks: keepBreaks).trim();
      if (text.isEmpty) continue;

      // Also detect inline Markdown tables if OCR didn't tag the block as table.
      final mdTable = _tryParseMarkdownTable(text);
      if (mdTable != null && mdTable.isNotEmpty) {
        for (var r = 0; r < mdTable.length; r++) {
          maxCols = math.max(maxCols, mdTable[r].length);
          rows.add(
            _ExcelRow(
              cells: mdTable[r],
              styleId: r == 0 ? _StyleIds.tableHeader : _StyleIds.tableCell,
              isTable: true,
            ),
          );
        }
        rows.add(const _ExcelRow(cells: [], styleId: _StyleIds.normal));
        continue;
      }

      if (block.type == BlockType.heading) {
        rows.add(
          _ExcelRow(
            cells: [_stripMarkdownMarkers(text)],
            styleId: _StyleIds.heading,
          ),
        );
        continue;
      }

      final lines = keepBreaks
          ? text.split('\n')
          : text.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty);
      for (final line in lines) {
        final cleaned = block.type == BlockType.listItem
            ? '• ${_stripMarkdownMarkers(line.trim())}'
            : _stripMarkdownMarkers(line.trim());
        if (cleaned.isEmpty) continue;
        rows.add(
          _ExcelRow(
            cells: [cleaned],
            styleId: _StyleIds.normal,
          ),
        );
      }
    }

    // Add mandatory small footer row at the bottom.
    rows.add(const _ExcelRow(cells: [], styleId: _StyleIds.normal));
    rows.add(
      const _ExcelRow(
        cells: [ExportFormattingOptions.mandatoryFooterText],
        styleId: _StyleIds.footer,
      ),
    );

    // Compute auto column widths from content length.
    final colWidths = List<double>.filled(maxCols, 14.0);
    for (final row in rows) {
      if (row.cells.isEmpty) continue;
      if (row.cells.length == 1 && !row.isTable && maxCols > 1) {
        // Single wide text row doesn't force narrow table columns huge.
        colWidths[0] = math.max(
          colWidths[0],
          math.min(48.0, row.cells[0].length * 0.75 + 4),
        );
        continue;
      }
      for (var c = 0; c < row.cells.length; c++) {
        final len = row.cells[c]
            .split('\n')
            .fold<int>(0, (m, l) => math.max(m, l.length));
        colWidths[c] = math.max(colWidths[c], math.min(55.0, len * 1.15 + 4));
      }
    }

    final sb = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..writeln(
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">',
      )
      ..writeln('<sheetViews>')
      ..writeln(
        '<sheetView rightToLeft="${isRtl ? '1' : '0'}" workbookViewId="0"/>',
      )
      ..writeln('</sheetViews>')
      ..writeln('<cols>');

    for (var c = 0; c < maxCols; c++) {
      final w = colWidths[c].toStringAsFixed(1);
      sb.writeln(
        '<col min="${c + 1}" max="${c + 1}" width="$w" customWidth="1"/>',
      );
    }
    sb
      ..writeln('</cols>')
      ..writeln('<sheetData>');

    for (var rIdx = 0; rIdx < rows.length; rIdx++) {
      final row = rows[rIdx];
      final excelRowNum = rIdx + 1;
      if (row.cells.isEmpty) {
        sb.writeln('<row r="$excelRowNum" ht="10" customHeight="1"/>');
        continue;
      }

      final maxLineCount = row.cells.fold<int>(
        1,
        (m, cell) => math.max(m, cell.split('\n').length),
      );
      final heightAttr = row.styleId == _StyleIds.heading
          ? ' ht="24" customHeight="1"'
          : row.styleId == _StyleIds.tableHeader
              ? ' ht="22" customHeight="1"'
              : maxLineCount > 1
                  ? ' ht="${(maxLineCount * 16 + 6).clamp(20, 200)}" customHeight="1"'
                  : '';

      sb.writeln('<row r="$excelRowNum"$heightAttr>');
      for (var cIdx = 0; cIdx < row.cells.length; cIdx++) {
        final colRef = '${_colLetter(cIdx)}$excelRowNum';
        final rawVal = row.cells[cIdx];
        if (rawVal.isEmpty) {
          sb.writeln('<c r="$colRef" s="${row.styleId}"/>');
        } else if (row.isTable &&
            row.styleId != _StyleIds.tableHeader &&
            _isStrictNumber(rawVal)) {
          sb.writeln(
            '<c r="$colRef" s="${row.styleId}" t="n"><v>${rawVal.trim()}</v></c>',
          );
        } else {
          sb.writeln(
            '<c r="$colRef" s="${row.styleId}" t="inlineStr">'
            '<is><t xml:space="preserve">${_xmlEscape(rawVal)}</t></is>'
            '</c>',
          );
        }
      }
      sb.writeln('</row>');
    }

    sb
      ..writeln('</sheetData>')
      ..writeln('<pageMargins left="0.5" right="0.5" top="0.6" bottom="0.6" header="0.3" footer="0.3"/>')
      ..writeln(
        '<headerFooter><oddFooter>&amp;L${_xmlEscape(ExportFormattingOptions.mandatoryFooterText)}</oddFooter></headerFooter>',
      )
      ..writeln('</worksheet>');
    return sb.toString();
  }

  List<List<String>>? _tryParseMarkdownTable(String text) {
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.length < 2) return null;
    if (!lines.every((l) => l.contains('|'))) return null;

    final separatorRe = RegExp(r'^\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)+\|?$');
    final parsed = <List<String>>[];
    for (final line in lines) {
      if (separatorRe.hasMatch(line)) continue;
      var trimmed = line;
      if (trimmed.startsWith('|')) trimmed = trimmed.substring(1);
      if (trimmed.endsWith('|')) {
        trimmed = trimmed.substring(0, trimmed.length - 1);
      }
      parsed.add(
        trimmed.split('|').map((c) => _stripMarkdownMarkers(c.trim())).toList(),
      );
    }
    return parsed.length >= 2 ? parsed : null;
  }

  String _stripMarkdownMarkers(String input) {
    return input
        .replaceAll(RegExp(r'^#{1,6}\s+'), '')
        .replaceAll('**', '')
        .replaceAll('__', '')
        .trim();
  }

  bool _isStrictNumber(String value) {
    final t = value.trim();
    if (t.isEmpty) return false;
    // Preserve codes/phone numbers with leading zero (e.g. "01012345678").
    if (t.length > 1 && t.startsWith('0') && !t.startsWith('0.')) return false;
    return RegExp(r'^-?\d+(\.\d+)?$').hasMatch(t);
  }

  String _colLetter(int index) {
    var n = index;
    final chars = <String>[];
    do {
      chars.add(String.fromCharCode(65 + (n % 26)));
      n = (n ~/ 26) - 1;
    } while (n >= 0);
    return chars.reversed.join();
  }

  String _sanitizeSheetName(String raw) {
    var name = raw.replaceAll(RegExp(r'[\\/\?\*\[\]:]'), ' ').trim();
    if (name.isEmpty) name = 'Sheet';
    if (name.length > 31) name = name.substring(0, 31).trim();
    return name;
  }

  String _ensureUniqueName(String candidate, Set<String> used) {
    if (!used.contains(candidate)) return candidate;
    for (var n = 2; n < 999; n++) {
      final suffix = ' ($n)';
      final maxBase = 31 - suffix.length;
      final base = candidate.length > maxBase
          ? candidate.substring(0, maxBase).trim()
          : candidate;
      final next = '$base$suffix';
      if (!used.contains(next)) return next;
    }
    return 'Sheet_${used.length + 1}';
  }

  String _normalizeHex(String hex, {required String fallback}) {
    final cleaned = hex.replaceAll('#', '').trim().toUpperCase();
    return RegExp(r'^[0-9A-F]{6}$').hasMatch(cleaned) ? cleaned : fallback;
  }

  String _xmlEscape(String input) {
    final filtered =
        input.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');
    return filtered
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  String _buildContentTypesXml(List<_SheetEntry> sheets) {
    final sb = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..writeln(
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">',
      )
      ..writeln(
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>',
      )
      ..writeln('<Default Extension="xml" ContentType="application/xml"/>')
      ..writeln(
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>',
      )
      ..writeln(
        '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>',
      );
    for (final s in sheets) {
      sb.writeln(
        '<Override PartName="/xl/worksheets/sheet${s.index}.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>',
      );
    }
    sb.writeln('</Types>');
    return sb.toString();
  }

  String _buildRootRelsXml() =>
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" '
      'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" '
      'Target="xl/workbook.xml"/>'
      '</Relationships>';

  String _buildWorkbookXml(List<_SheetEntry> sheets) {
    final sb = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..writeln(
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">',
      )
      ..writeln('<sheets>');
    for (final s in sheets) {
      sb.writeln(
        '<sheet name="${_xmlEscape(s.name)}" sheetId="${s.index}" r:id="rId${s.index}"/>',
      );
    }
    sb
      ..writeln('</sheets>')
      ..writeln('</workbook>');
    return sb.toString();
  }

  String _buildWorkbookRelsXml(List<_SheetEntry> sheets) {
    final sb = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..writeln(
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">',
      );
    for (final s in sheets) {
      sb.writeln(
        '<Relationship Id="rId${s.index}" '
        'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" '
        'Target="worksheets/sheet${s.index}.xml"/>',
      );
    }
    sb
      ..writeln(
        '<Relationship Id="rId${sheets.length + 1}" '
        'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" '
        'Target="styles.xml"/>',
      )
      ..writeln('</Relationships>');
    return sb.toString();
  }

  String _buildStylesXml({
    required String fontName,
    required double bodyFontPt,
    required String headerFillHex,
    required String headingColorHex,
  }) {
    final safeFont = _xmlEscape(fontName);
    final bodySize = bodyFontPt.toStringAsFixed(0);
    final headingSize = (bodyFontPt + 2).clamp(11.0, 22.0).toStringAsFixed(0);
    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <fonts count="4">
    <font><sz val="$bodySize"/><color rgb="FF1F2937"/><name val="$safeFont"/></font>
    <font><b/><sz val="$headingSize"/><color rgb="FF$headingColorHex"/><name val="$safeFont"/></font>
    <font><b/><sz val="$bodySize"/><color rgb="FF0F172A"/><name val="$safeFont"/></font>
    <font><i/><sz val="8"/><color rgb="FF64748B"/><name val="$safeFont"/></font>
  </fonts>
  <fills count="3">
    <fill><patternFill patternType="none"/></fill>
    <fill><patternFill patternType="gray125"/></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF$headerFillHex"/><bgColor indexed="64"/></patternFill></fill>
  </fills>
  <borders count="2">
    <border><left/><right/><top/><bottom/><diagonal/></border>
    <border>
      <left style="thin"><color rgb="FFCBD5E1"/></left>
      <right style="thin"><color rgb="FFCBD5E1"/></right>
      <top style="thin"><color rgb="FFCBD5E1"/></top>
      <bottom style="thin"><color rgb="FFCBD5E1"/></bottom>
      <diagonal/>
    </border>
  </borders>
  <cellStyleXfs count="1">
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0"/>
  </cellStyleXfs>
  <cellXfs count="5">
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment vertical="center" wrapText="1" readingOrder="0"/></xf>
    <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment vertical="center" wrapText="1" readingOrder="0"/></xf>
    <xf numFmtId="0" fontId="2" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center" wrapText="1" readingOrder="0"/></xf>
    <xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment vertical="center" wrapText="1" readingOrder="0"/></xf>
    <xf numFmtId="0" fontId="3" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment horizontal="left" vertical="center"/></xf>
  </cellXfs>
</styleSheet>''';
  }
}

abstract final class _StyleIds {
  static const int normal = 0;
  static const int heading = 1;
  static const int tableHeader = 2;
  static const int tableCell = 3;
  static const int footer = 4;
}

class _ExcelRow {
  const _ExcelRow({
    required this.cells,
    required this.styleId,
    this.isTable = false,
  });

  final List<String> cells;
  final int styleId;
  final bool isTable;
}

class _SheetEntry {
  const _SheetEntry({
    required this.index,
    required this.name,
    required this.xml,
  });

  final int index;
  final String name;
  final String xml;
}

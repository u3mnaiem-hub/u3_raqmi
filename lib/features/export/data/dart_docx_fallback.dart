import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../../core/utils/bidi_utils.dart';
import '../../documents/domain/models/layout_models.dart';
import '../domain/export_options.dart';

/// Lightweight offline-only Dart DOCX fallback with proper OOXML RTL flags
/// (`w:bidi`, `w:rtl`, `w:szCs`, `w:bCs`, `w:lang`, `w:rFonts w:cs`).
/// Primary DOCX generation MUST run on Firebase Cloud Functions (`docx` npm lib).
class DartDocxFallback {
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
    for (var pi = 0; pi < pages.length; pi++) {
      final page = pages[pi];
      for (final block in page.blocks) {
        final isRtl = block.direction == 'rtl';
        final jc = switch (block.alignment) {
          TextAlignment.center => 'center',
          TextAlignment.justify => 'both',
          TextAlignment.left => isRtl ? 'end' : 'start',
          TextAlignment.right => isRtl ? 'start' : 'end',
        };
        final text = block.plainText(preserveLineBreaks: options.preserveLineBreaks);
        final runs = BidiUtils.splitByScript(
          text,
          defaultDirection: block.direction,
          arabicLocale: options.arabicLocale,
        );
        body.write('<w:p><w:pPr>');
        if (isRtl) body.write('<w:bidi/>');
        body.write('<w:jc w:val="$jc"/></w:pPr>');
        for (final r in runs) {
          final font = _esc(options.arabicFontFamily);
          body.write('<w:r><w:rPr>');
          body.write('<w:rFonts w:ascii="$font" w:hAnsi="$font" w:cs="$font"/>');
          body.write('<w:sz w:val="24"/><w:szCs w:val="24"/>');
          if (block.type == BlockType.heading) body.write('<w:b/><w:bCs/>');
          if (r.isRtl) body.write('<w:rtl/>');
          body.write('<w:lang w:val="en-US" w:bidi="${options.arabicLocale}"/>');
          body.write('</w:rPr><w:t xml:space="preserve">${_esc(r.text)}</w:t></w:r>');
        }
        body.write('</w:p>');
      }
      if (pi < pages.length - 1) {
        body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
      }
    }

    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>$body<w:sectPr><w:bidi/></w:sectPr></w:body>
</w:document>''';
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

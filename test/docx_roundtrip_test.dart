import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:u3_raqmi/core/utils/box_converter.dart';
import 'package:u3_raqmi/features/documents/domain/models/layout_models.dart';
import 'package:u3_raqmi/features/export/data/dart_docx_fallback.dart';
import 'package:u3_raqmi/features/export/domain/export_options.dart';

void main() {
  group('DartDocxFallback round-trip OOXML verification', () {
    test('produces valid DOCX ZIP with RTL flags, borders, header, and mandatory footer', () {
      const page = PageLayout(
        widthPx: 2480,
        heightPx: 3508,
        readingDirection: 'rtl',
        blocks: [
          OcrBlock(
            id: 'h1',
            type: BlockType.heading,
            box: NormalizedBox(left: 0.1, top: 0.05, right: 0.9, bottom: 0.12),
            direction: 'rtl',
            lines: [
              OcrLine(
                text: 'تقرير المبيعات 2026',
                box: NormalizedBox(left: 0.1, top: 0.05, right: 0.9, bottom: 0.12),
                direction: 'rtl',
              ),
            ],
          ),
          OcrBlock(
            id: 'p1',
            type: BlockType.paragraph,
            box: NormalizedBox(left: 0.1, top: 0.15, right: 0.9, bottom: 0.30),
            direction: 'rtl',
            lines: [
              OcrLine(
                text: 'تم فتح ملف PDF بنجاح اليوم.',
                box: NormalizedBox(left: 0.1, top: 0.15, right: 0.9, bottom: 0.30),
                direction: 'rtl',
              ),
            ],
          ),
        ],
      );

      final bytes = DartDocxFallback().generateMinimalDocx(
        documentTitle: 'test_doc',
        pages: const [page],
        options: const ExportOptions(
          arabicFontFamily: 'Traditional Arabic',
          formatting: ExportFormattingOptions(
            paperSize: PaperSizeOption.a4,
            orientation: PageOrientationOption.landscape,
            headerMode: PageHeaderMode.firstPageOnly,
            headerText: 'ترويسة الصفحة الأولى',
            styleHeadingsColorUnderline: true,
            headingColorHex: 'B91C1C',
            watermarkText: 'نسخة تجريبية',
            addPageBorder: true,
            autoNumberPages: true,
            includeDateTimeFooter: true,
          ),
        ),
      );

      final archive = ZipDecoder().decodeBytes(bytes);
      final files = {for (final f in archive.files) f.name: f};

      expect(files.containsKey('[Content_Types].xml'), isTrue);
      expect(files.containsKey('word/document.xml'), isTrue);
      expect(files.containsKey('word/footer1.xml'), isTrue);
      expect(files.containsKey('word/header1.xml'), isTrue);

      final docXml = utf8.decode(files['word/document.xml']!.content as List<int>);
      final footerXml = utf8.decode(files['word/footer1.xml']!.content as List<int>);
      final headerXml = utf8.decode(files['word/header1.xml']!.content as List<int>);

      expect(docXml, contains('<w:bidi/>'));
      expect(docXml, contains('<w:rtl/>'));
      expect(docXml, contains('<w:szCs'));
      expect(docXml, contains('<w:bCs/>'));
      expect(docXml, contains('w:orient="landscape"'));
      expect(docXml, contains('<w:pgBorders'));
      expect(docXml, contains('<w:u w:val="single"/>'));
      expect(docXml, contains('<w:titlePg/>'));
      expect(docXml, contains('w:footerReference w:type="first"'));
      expect(docXml, contains('w:footerReference w:type="default"'));
      expect(footerXml, contains('U3 Degitizer'));
      expect(footerXml, contains('<w:jc w:val="left"/>'));
      expect(footerXml, contains('PAGE'));
      expect(docXml, contains('w:color w:val="B91C1C"'));
      expect(headerXml, contains('ترويسة الصفحة الأولى'));
      expect(headerXml, contains('نسخة تجريبية'));
      expect(headerXml, contains('rotation:315'));
    });
  });
}

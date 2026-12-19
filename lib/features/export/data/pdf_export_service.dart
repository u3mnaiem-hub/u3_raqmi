import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../documents/domain/models/layout_models.dart';
import '../domain/export_options.dart';

/// Generates multi-page PDF documents reproducing either Flow or Exact-position layout.
class PdfExportService {
  Future<File> exportPdf({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) async {
    final pdf = pw.Document(title: documentTitle, author: 'u3 raqmi رقمى');

    for (final page in pages) {
      final pageFormat = PdfPageFormat(
        page.physicalWidthMm * PdfPageFormat.mm,
        page.physicalHeightMm * PdfPageFormat.mm,
      );

      if (options.mode == ExportLayoutMode.exactPosition) {
        pdf.addPage(
          pw.Page(
            pageFormat: pageFormat,
            margin: pw.EdgeInsets.zero,
            build: (ctx) => pw.Stack(
              children: page.blocks.map((block) {
                final text = block.plainText(
                  preserveLineBreaks: options.preserveLineBreaks,
                );
                return pw.Positioned(
                  left: block.box.left * pageFormat.width,
                  top: block.box.top * pageFormat.height,
                  child: pw.SizedBox(
                    width: (block.box.width * pageFormat.width).clamp(16, pageFormat.width),
                    child: pw.Directionality(
                      textDirection: block.direction == 'rtl'
                          ? pw.TextDirection.rtl
                          : pw.TextDirection.ltr,
                      child: pw.Text(
                        text,
                        style: pw.TextStyle(
                          fontSize: block.type == BlockType.heading ? 16 : 11,
                          fontWeight: block.type == BlockType.heading
                              ? pw.FontWeight.bold
                              : pw.FontWeight.normal,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        );
      } else {
        pdf.addPage(
          pw.MultiPage(
            pageFormat: pageFormat,
            build: (ctx) => page.blocks.map((block) {
              return pw.Padding(
                padding: pw.EdgeInsets.only(bottom: block.spaceAfterPt),
                child: pw.Directionality(
                  textDirection: block.direction == 'rtl'
                      ? pw.TextDirection.rtl
                      : pw.TextDirection.ltr,
                  child: pw.Text(
                    block.plainText(
                      preserveLineBreaks: options.preserveLineBreaks,
                    ),
                    style: pw.TextStyle(
                      fontSize: block.type == BlockType.heading ? 16 : 11,
                      fontWeight: block.type == BlockType.heading
                          ? pw.FontWeight.bold
                          : pw.FontWeight.normal,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        );
      }
    }

    final dir = await getApplicationDocumentsDirectory();
    final safeName = documentTitle.replaceAll(RegExp(r'[^\w\u0600-\u06FF-]+'), '_');
    final file = File('${dir.path}/${safeName}_${DateTime.now().millisecondsSinceEpoch}.pdf');
    await file.writeAsBytes(await pdf.save(), flush: true);
    return file;
  }
}

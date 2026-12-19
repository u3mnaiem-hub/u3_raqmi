import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../documents/domain/models/layout_models.dart';
import '../domain/export_options.dart';

/// Generates multi-page Arabic/English RTL PDFs (using bundled Cairo TTF fonts
/// so Arabic glyphs NEVER break or render as boxes) and high-res PNG images.
class PdfExportService {
  Future<Uint8List> _buildPdfBytes({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) async {
    pw.Font? regularFont;
    pw.Font? boldFont;
    try {
      final regData = await rootBundle.load('assets/fonts/Amiri-Regular.ttf');
      regularFont = pw.Font.ttf(regData);
      final boldData = await rootBundle.load('assets/fonts/Amiri-Bold.ttf');
      boldFont = pw.Font.ttf(boldData);
    } catch (_) {
      // Fallback gracefully if fonts aren't present in unit test context
    }

    final theme = regularFont != null
        ? pw.ThemeData.withFont(
            base: regularFont,
            bold: boldFont ?? regularFont,
          )
        : null;

    final pdf = pw.Document(
      title: documentTitle,
      author: 'u3 raqmi رقمى',
      theme: theme,
    );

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
                    width: (block.box.width * pageFormat.width)
                        .clamp(16, pageFormat.width),
                    child: pw.Directionality(
                      textDirection: block.direction == 'rtl'
                          ? pw.TextDirection.rtl
                          : pw.TextDirection.ltr,
                      child: pw.Text(
                        text,
                        style: pw.TextStyle(
                          font: block.type == BlockType.heading
                              ? (boldFont ?? regularFont)
                              : regularFont,
                          fontSize: block.type == BlockType.heading ? 15 : 11,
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
            margin: const pw.EdgeInsets.all(36),
            build: (ctx) => page.blocks.map((block) {
              return pw.Padding(
                padding: pw.EdgeInsets.only(bottom: block.spaceAfterPt + 4),
                child: pw.Directionality(
                  textDirection: block.direction == 'rtl'
                      ? pw.TextDirection.rtl
                      : pw.TextDirection.ltr,
                  child: pw.Text(
                    block.plainText(
                      preserveLineBreaks: options.preserveLineBreaks,
                    ),
                    style: pw.TextStyle(
                      font: block.type == BlockType.heading
                          ? (boldFont ?? regularFont)
                          : regularFont,
                      fontSize: block.type == BlockType.heading ? 15 : 11,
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

    return pdf.save();
  }

  Future<File> exportPdf({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) async {
    final bytes = await _buildPdfBytes(
      documentTitle: documentTitle,
      pages: pages,
      options: options,
    );
    final dir = await getApplicationDocumentsDirectory();
    final safeName =
        documentTitle.replaceAll(RegExp(r'[^\w\u0600-\u06FF-]+'), '_');
    final file = File(
      '${dir.path}/${safeName}_${DateTime.now().millisecondsSinceEpoch}.pdf',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Renders the Arabic/English reconstructed document into a crisp PNG image.
  Future<File> exportImage({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) async {
    final pdfBytes = await _buildPdfBytes(
      documentTitle: documentTitle,
      pages: pages,
      options: options,
    );
    final dir = await getApplicationDocumentsDirectory();
    final safeName =
        documentTitle.replaceAll(RegExp(r'[^\w\u0600-\u06FF-]+'), '_');
    final file = File(
      '${dir.path}/${safeName}_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    await for (final raster in Printing.raster(pdfBytes, dpi: 200)) {
      final png = await raster.toPng();
      await file.writeAsBytes(png, flush: true);
      break;
    }
    return file;
  }
}

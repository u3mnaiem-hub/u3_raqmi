import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../documents/domain/models/layout_models.dart';
import '../domain/export_options.dart';

/// Generates multi-page Arabic/English RTL PDFs (using bundled Amiri TTF fonts)
/// and crisp PNG images with all formatting options + mandatory "U3M degitizer app" footer.
class PdfExportService {
  static const PdfColor _headingAccent = PdfColor.fromInt(0xFF0F4C5C);
  static const PdfColor _footerGrey = PdfColor.fromInt(0xFF666666);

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

    final fmt = options.formatting;
    final smartA4 = fmt.smartReflowLayout;
    final nowStr = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());

    final theme = regularFont != null
        ? pw.ThemeData.withFont(
            base: regularFont,
            bold: boldFont ?? regularFont,
          )
        : null;

    final pdf = pw.Document(
      title: documentTitle,
      author: ExportFormattingOptions.mandatoryFooterText,
      theme: theme,
    );

    int paragraphCounter = 0;

    pw.Widget buildFooterWidget(int pageNumber, bool hasExistingPageNum) {
      final parts = <String>[ExportFormattingOptions.mandatoryFooterText];
      if (fmt.includeDateTimeFooter) parts.add(nowStr);
      if (fmt.autoNumberPages && !hasExistingPageNum) {
        parts.add('$pageNumber');
      }
      return pw.Container(
        alignment: pw.Alignment.center,
        padding: const pw.EdgeInsets.only(top: 6),
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            top: pw.BorderSide(color: PdfColors.grey300, width: 0.5),
          ),
        ),
        child: pw.Text(
          parts.join('  |  '),
          style: pw.TextStyle(
            font: regularFont,
            fontSize: 8,
            color: _footerGrey,
          ),
        ),
      );
    }

    for (var pi = 0; pi < pages.length; pi++) {
      final page = pages[pi];
      final hasExistingPageNum =
          page.blocks.any((b) => b.type == BlockType.pageNumber);
      final pageFormat = smartA4
          ? PdfPageFormat.a4
          : PdfPageFormat(
              page.physicalWidthMm * PdfPageFormat.mm,
              page.physicalHeightMm * PdfPageFormat.mm,
            );

      final pageDecoration = fmt.addPageBorder
          ? pw.BoxDecoration(
              border: pw.Border.all(color: _headingAccent, width: 1.5),
            )
          : null;

      if (!smartA4 && options.mode == ExportLayoutMode.exactPosition) {
        pdf.addPage(
          pw.Page(
            pageFormat: pageFormat,
            margin: const pw.EdgeInsets.all(14),
            build: (ctx) => pw.Container(
              decoration: pageDecoration,
              child: pw.Stack(
                children: [
                  ...page.blocks.map((block) {
                    var text = block.plainText(
                      preserveLineBreaks: options.preserveLineBreaks,
                    );
                    if (block.type == BlockType.paragraph &&
                        text.trim().isNotEmpty) {
                      if (fmt.paragraphListStyle ==
                          ParagraphListStyle.numbered) {
                        paragraphCounter++;
                        text = '$paragraphCounter. $text';
                      } else if (fmt.paragraphListStyle ==
                          ParagraphListStyle.bullets) {
                        text = '• $text';
                      }
                    }
                    final isHeading = block.type == BlockType.heading;
                    final styleHeading =
                        isHeading && fmt.styleHeadingsColorUnderline;
                    return pw.Positioned(
                      left: block.box.left * (pageFormat.width - 28),
                      top: block.box.top * (pageFormat.height - 56),
                      child: pw.SizedBox(
                        width: (block.box.width * (pageFormat.width - 28))
                            .clamp(16, pageFormat.width - 28),
                        child: pw.Directionality(
                          textDirection: block.direction == 'rtl'
                              ? pw.TextDirection.rtl
                              : pw.TextDirection.ltr,
                          child: pw.Text(
                            text,
                            style: pw.TextStyle(
                              font: isHeading
                                  ? (boldFont ?? regularFont)
                                  : regularFont,
                              fontSize: isHeading ? 15 : 11,
                              fontWeight: isHeading
                                  ? pw.FontWeight.bold
                                  : pw.FontWeight.normal,
                              color: styleHeading ? _headingAccent : null,
                              decoration: styleHeading
                                  ? pw.TextDecoration.underline
                                  : pw.TextDecoration.none,
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                  pw.Positioned(
                    left: 12,
                    right: 12,
                    bottom: 8,
                    child: buildFooterWidget(pi + 1, hasExistingPageNum),
                  ),
                ],
              ),
            ),
          ),
        );
      } else {
        pdf.addPage(
          pw.MultiPage(
            pageTheme: pw.PageTheme(
              pageFormat: pageFormat,
              margin: const pw.EdgeInsets.all(28),
              theme: theme,
              buildBackground: fmt.addPageBorder
                  ? (_) => pw.FullPage(
                        ignoreMargins: true,
                        child: pw.Container(
                          margin: const pw.EdgeInsets.all(14),
                          decoration: pageDecoration,
                        ),
                      )
                  : null,
            ),
            footer: (ctx) =>
                buildFooterWidget(ctx.pageNumber, hasExistingPageNum),
            build: (ctx) => page.blocks.map((block) {
              var text = block.plainText(
                preserveLineBreaks:
                    smartA4 ? false : options.preserveLineBreaks,
              );
              if (smartA4) {
                text = text.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
              }
              if (block.type == BlockType.paragraph && text.trim().isNotEmpty) {
                if (fmt.paragraphListStyle == ParagraphListStyle.numbered) {
                  paragraphCounter++;
                  text = '$paragraphCounter. $text';
                } else if (fmt.paragraphListStyle ==
                    ParagraphListStyle.bullets) {
                  text = '• $text';
                }
              }
              final isHeading = block.type == BlockType.heading;
              final styleHeading = isHeading && fmt.styleHeadingsColorUnderline;
              return pw.Padding(
                padding: pw.EdgeInsets.only(bottom: block.spaceAfterPt + 4),
                child: pw.Directionality(
                  textDirection: block.direction == 'rtl'
                      ? pw.TextDirection.rtl
                      : pw.TextDirection.ltr,
                  child: pw.Text(
                    text,
                    textAlign: (smartA4 &&
                            block.type == BlockType.paragraph &&
                            text.length > 45)
                        ? pw.TextAlign.justify
                        : null,
                    style: pw.TextStyle(
                      font:
                          isHeading ? (boldFont ?? regularFont) : regularFont,
                      fontSize: isHeading ? 15 : 11,
                      fontWeight: isHeading
                          ? pw.FontWeight.bold
                          : pw.FontWeight.normal,
                      color: styleHeading ? _headingAccent : null,
                      decoration: styleHeading
                          ? pw.TextDecoration.underline
                          : pw.TextDecoration.none,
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

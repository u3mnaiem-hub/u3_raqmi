import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../core/utils/bidi_utils.dart';
import '../../documents/domain/models/layout_models.dart';
import '../domain/export_options.dart';

/// Generates multi-page Arabic/English RTL PDFs (using bundled Amiri TTF fonts)
/// and crisp PNG images with paper size, portrait/landscape, custom margins,
/// custom footer height, optional header (first page / all pages), optional
/// embedded source images, and mandatory "U3M degitizer app" footer.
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
    } catch (_) {}

    final fmt = options.formatting;
    final smartReflow = fmt.smartReflowLayout;
    final nowStr = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());
    final (wMm, hMm) = fmt.resolvedPageSizeMm;
    final configuredFormat = PdfPageFormat(
      wMm * PdfPageFormat.mm,
      hMm * PdfPageFormat.mm,
    );
    final marginPt = fmt.marginMm * PdfPageFormat.mm;
    final footerHeightPt = fmt.footerHeightMm * PdfPageFormat.mm;
    final hasHeader =
        fmt.headerMode != PageHeaderMode.none && fmt.headerText.trim().isNotEmpty;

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

    pw.Widget? buildHeaderWidget(int pageNumber) {
      if (!hasHeader) return null;
      if (fmt.headerMode == PageHeaderMode.firstPageOnly && pageNumber != 1) {
        return null;
      }
      final dir = BidiUtils.inferDirection(fmt.headerText);
      return pw.Container(
        alignment: pw.Alignment.center,
        padding: const pw.EdgeInsets.only(bottom: 6),
        margin: const pw.EdgeInsets.only(bottom: 8),
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.6),
          ),
        ),
        child: pw.Directionality(
          textDirection:
              dir == 'rtl' ? pw.TextDirection.rtl : pw.TextDirection.ltr,
          child: pw.Text(
            fmt.headerText.trim(),
            style: pw.TextStyle(
              font: boldFont ?? regularFont,
              fontSize: 10,
              fontWeight: pw.FontWeight.bold,
              color: _headingAccent,
            ),
          ),
        ),
      );
    }

    pw.Widget buildFooterWidget(int pageNumber, bool hasExistingPageNum) {
      final parts = <String>[ExportFormattingOptions.mandatoryFooterText];
      if (fmt.includeDateTimeFooter) parts.add(nowStr);
      if (fmt.autoNumberPages && !hasExistingPageNum) {
        parts.add('$pageNumber');
      }
      return pw.Container(
        height: footerHeightPt,
        alignment: pw.Alignment.center,
        padding: const pw.EdgeInsets.only(top: 4),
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
      final pageFormat = configuredFormat;

      final pageDecoration = fmt.addPageBorder
          ? pw.BoxDecoration(
              border: pw.Border.all(color: _headingAccent, width: 1.5),
            )
          : null;

      if (!smartReflow && options.mode == ExportLayoutMode.exactPosition) {
        final headerWidget = buildHeaderWidget(pi + 1);
        pdf.addPage(
          pw.Page(
            pageFormat: pageFormat,
            margin: pw.EdgeInsets.all(marginPt * 0.5),
            build: (ctx) => pw.Container(
              decoration: pageDecoration,
              child: pw.Stack(
                children: [
                  if (headerWidget != null)
                    pw.Positioned(
                      left: 12,
                      right: 12,
                      top: 8,
                      child: headerWidget,
                    ),
                  ...page.blocks.map((block) {
                    if (block.isVisualRegion) {
                      if (!fmt.includeSourceImages) return pw.SizedBox.shrink();
                      final p = block.croppedImagePath;
                      if (p == null || !File(p).existsSync()) {
                        return pw.SizedBox.shrink();
                      }
                      final imgBytes = File(p).readAsBytesSync();
                      return pw.Positioned(
                        left: block.box.left * (pageFormat.width - marginPt),
                        top: block.box.top *
                            (pageFormat.height - marginPt - footerHeightPt),
                        child: pw.Image(
                          pw.MemoryImage(imgBytes),
                          width: (block.box.width *
                                  (pageFormat.width - marginPt))
                              .clamp(24, pageFormat.width - marginPt),
                        ),
                      );
                    }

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
                      left: block.box.left * (pageFormat.width - marginPt),
                      top: block.box.top *
                          (pageFormat.height - marginPt - footerHeightPt),
                      child: pw.SizedBox(
                        width: (block.box.width * (pageFormat.width - marginPt))
                            .clamp(16, pageFormat.width - marginPt),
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
                    bottom: 4,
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
              margin: pw.EdgeInsets.all(marginPt),
              theme: theme,
              buildBackground: fmt.addPageBorder
                  ? (_) => pw.FullPage(
                        ignoreMargins: true,
                        child: pw.Container(
                          margin: pw.EdgeInsets.all(marginPt * 0.5),
                          decoration: pageDecoration,
                        ),
                      )
                  : null,
            ),
            header: (ctx) =>
                buildHeaderWidget(ctx.pageNumber) ?? pw.SizedBox.shrink(),
            footer: (ctx) =>
                buildFooterWidget(ctx.pageNumber, hasExistingPageNum),
            build: (ctx) => page.blocks.map((block) {
              if (block.isVisualRegion) {
                if (!fmt.includeSourceImages) return pw.SizedBox.shrink();
                final p = block.croppedImagePath;
                if (p == null || !File(p).existsSync()) {
                  return pw.SizedBox.shrink();
                }
                final imgBytes = File(p).readAsBytesSync();
                return pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 8),
                  child: pw.Center(
                    child: pw.Image(
                      pw.MemoryImage(imgBytes),
                      height: 180,
                      fit: pw.BoxFit.contain,
                    ),
                  ),
                );
              }

              var text = block.plainText(
                preserveLineBreaks:
                    smartReflow ? false : options.preserveLineBreaks,
              );
              if (smartReflow) {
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
                    textAlign: (smartReflow &&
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

  /// Searchable PDF (Section 7): enhanced/original scanned image as background
  /// with an invisible positioned Arabic+English text layer for search & copy.
  Future<File> exportSearchablePdf({
    required String documentTitle,
    required List<PageLayout> pages,
    required List<String> pageImagePaths,
    required ExportOptions options,
  }) async {
    pw.Font? regularFont;
    try {
      final regData = await rootBundle.load('assets/fonts/Amiri-Regular.ttf');
      regularFont = pw.Font.ttf(regData);
    } catch (_) {}

    final fmt = options.formatting;
    final (wMm, hMm) = fmt.resolvedPageSizeMm;
    final pageFormat = PdfPageFormat(
      wMm * PdfPageFormat.mm,
      hMm * PdfPageFormat.mm,
    );

    final pdf = pw.Document(
      title: documentTitle,
      author: ExportFormattingOptions.mandatoryFooterText,
    );

    for (var pi = 0; pi < pages.length; pi++) {
      final page = pages[pi];
      final imgPath = pi < pageImagePaths.length ? pageImagePaths[pi] : null;
      final imgBytes = (imgPath != null && File(imgPath).existsSync())
          ? File(imgPath).readAsBytesSync()
          : null;

      pdf.addPage(
        pw.Page(
          pageFormat: pageFormat,
          margin: pw.EdgeInsets.zero,
          build: (ctx) => pw.Stack(
            children: [
              if (imgBytes != null)
                pw.Positioned.fill(
                  child: pw.Image(
                    pw.MemoryImage(imgBytes),
                    fit: pw.BoxFit.contain,
                  ),
                ),
              // Invisible selectable/searchable text layer positioned by word/line boxes
              ...page.blocks.expand((block) {
                if (block.isVisualRegion) return const <pw.Widget>[];
                return block.lines.map((line) {
                  return pw.Positioned(
                    left: line.box.left * pageFormat.width,
                    top: line.box.top * pageFormat.height,
                    child: pw.Opacity(
                      opacity: 0.01,
                      child: pw.Directionality(
                        textDirection: line.direction == 'rtl'
                            ? pw.TextDirection.rtl
                            : pw.TextDirection.ltr,
                        child: pw.Text(
                          line.text,
                          style: pw.TextStyle(
                            font: regularFont,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ),
                  );
                });
              }),
              pw.Positioned(
                left: 12,
                right: 12,
                bottom: 6,
                child: pw.Center(
                  child: pw.Text(
                    ExportFormattingOptions.mandatoryFooterText,
                    style: pw.TextStyle(
                      font: regularFont,
                      fontSize: 7,
                      color: _footerGrey,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final dir = await getApplicationDocumentsDirectory();
    final safeName =
        documentTitle.replaceAll(RegExp(r'[^\w\u0600-\u06FF-]+'), '_');
    final file = File(
      '${dir.path}/${safeName}_searchable_${DateTime.now().millisecondsSinceEpoch}.pdf',
    );
    await file.writeAsBytes(await pdf.save(), flush: true);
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

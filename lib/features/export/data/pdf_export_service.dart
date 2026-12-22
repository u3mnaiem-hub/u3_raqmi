import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../core/utils/bidi_utils.dart';
import '../../../core/utils/rich_markdown_parser.dart';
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
    final headingColor = PdfColor.fromInt(
      int.tryParse('0xFF${fmt.headingColorHex}') ?? 0xFF0F4C5C,
    );
    final borderColor = PdfColor.fromInt(
      int.tryParse('0xFF${fmt.pageBorderColorHex}') ?? 0xFF0F4C5C,
    );
    final wmText = fmt.watermarkText.trim();
    final (wMm, hMm) = fmt.resolvedPageSizeMm;
    final configuredFormat = PdfPageFormat(
      wMm * PdfPageFormat.mm,
      hMm * PdfPageFormat.mm,
    );
    final marginPt = fmt.marginMm * PdfPageFormat.mm;
    final footerHeightPt = fmt.effectiveFooterHeightMm * PdfPageFormat.mm;
    final hasHeader =
        fmt.headerMode != PageHeaderMode.none && fmt.headerText.trim().isNotEmpty;
    final hasLogoFile = fmt.customLogoPath.isNotEmpty &&
        File(fmt.customLogoPath).existsSync();
    final logoBytes =
        hasLogoFile ? File(fmt.customLogoPath).readAsBytesSync() : null;
    final logoInHeader = logoBytes != null &&
        (fmt.customLogoPlacement == CustomLogoPlacement.topRight ||
            fmt.customLogoPlacement == CustomLogoPlacement.topCenter ||
            fmt.customLogoPlacement == CustomLogoPlacement.topLeft);
    final logoAsWatermark = logoBytes != null &&
        fmt.customLogoPlacement == CustomLogoPlacement.watermark;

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
      final showHeaderText = hasHeader &&
          !(fmt.headerMode == PageHeaderMode.firstPageOnly && pageNumber != 1);
      final showDateTime = fmt.includeDateTimeFooter;
      if (!showHeaderText && !logoInHeader && !showDateTime) return null;

      final headerItems = <pw.Widget>[];
      if (showDateTime) {
        final dtAlign = switch (fmt.dateTimeAlignment) {
          HorizontalSlot.right => pw.Alignment.centerRight,
          HorizontalSlot.center => pw.Alignment.center,
          HorizontalSlot.left => pw.Alignment.centerLeft,
        };
        headerItems.add(
          pw.Align(
            alignment: dtAlign,
            child: pw.Text(
              nowStr,
              style: pw.TextStyle(
                font: regularFont,
                fontSize: 8,
                color: _footerGrey,
              ),
            ),
          ),
        );
      }
      if (logoInHeader) {
        final logoAlign = switch (fmt.customLogoPlacement) {
          CustomLogoPlacement.topRight => pw.Alignment.centerRight,
          CustomLogoPlacement.topLeft => pw.Alignment.centerLeft,
          _ => pw.Alignment.center,
        };
        headerItems.add(
          pw.Align(
            alignment: logoAlign,
            child: pw.Image(
              pw.MemoryImage(logoBytes),
              height: 36,
              fit: pw.BoxFit.contain,
            ),
          ),
        );
      }
      if (showHeaderText) {
        final dir = BidiUtils.inferDirection(fmt.headerText);
        headerItems.add(
          pw.Padding(
            padding: pw.EdgeInsets.only(top: logoInHeader ? 4 : 0),
            child: pw.Directionality(
              textDirection:
                  dir == 'rtl' ? pw.TextDirection.rtl : pw.TextDirection.ltr,
              child: pw.Text(
                fmt.headerText.trim(),
                style: pw.TextStyle(
                  font: boldFont ?? regularFont,
                  fontSize: 10,
                  fontWeight: pw.FontWeight.bold,
                  color: headingColor,
                ),
              ),
            ),
          ),
        );
      }

      return pw.Container(
        alignment: pw.Alignment.center,
        padding: const pw.EdgeInsets.only(bottom: 6),
        margin: const pw.EdgeInsets.only(bottom: 8),
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.6),
          ),
        ),
        child: pw.Column(
          mainAxisSize: pw.MainAxisSize.min,
          children: headerItems,
        ),
      );
    }

    pw.Widget buildFooterWidget(
      int pageNumber,
      bool hasExistingPageNum, {
      required bool allowQrOnPage,
    }) {
      String slotText(HorizontalSlot slot) {
        final parts = <String>[];
        if (fmt.footerAlignment == slot) {
          parts.add(ExportFormattingOptions.mandatoryFooterText);
        }
        if (fmt.autoNumberPages &&
            !hasExistingPageNum &&
            fmt.pageNumberAlignment == slot) {
          parts.add('$pageNumber');
        }
        return parts.join('  |  ');
      }

      final style = pw.TextStyle(
        font: regularFont,
        fontSize: 8,
        color: _footerGrey,
      );

      final centerText = slotText(HorizontalSlot.center);
      final website = fmt.customFooterWebsite.trim();
      final showQrHere = fmt.hasFooterQrCode && allowQrOnPage;
      final centerChildren = <pw.Widget>[];
      if (showQrHere) {
        centerChildren.add(
          pw.BarcodeWidget(
            barcode: pw.Barcode.qrCode(),
            data: website,
            width: 28,
            height: 28,
            drawText: false,
          ),
        );
        centerChildren.add(pw.SizedBox(height: 1.5));
      }
      if (fmt.hasCustomFooterWebsite) {
        centerChildren.add(
          pw.Text(
            website,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              font: regularFont,
              fontSize: 7.5,
              color: const PdfColor.fromInt(0xFF1D4ED8),
            ),
          ),
        );
      }
      if (centerText.isNotEmpty) {
        centerChildren.add(
          pw.Text(centerText, textAlign: pw.TextAlign.center, style: style),
        );
      }

      return pw.Container(
        constraints: pw.BoxConstraints(minHeight: footerHeightPt),
        padding: const pw.EdgeInsets.only(top: 4),
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            top: pw.BorderSide(color: PdfColors.grey300, width: 0.5),
          ),
        ),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Expanded(
              child: pw.Align(
                alignment: pw.Alignment.centerLeft,
                child: pw.Text(slotText(HorizontalSlot.left), style: style),
              ),
            ),
            pw.Expanded(
              flex: fmt.hasCustomFooterWebsite ? 2 : 1,
              child: pw.Column(
                mainAxisSize: pw.MainAxisSize.min,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: centerChildren,
              ),
            ),
            pw.Expanded(
              child: pw.Align(
                alignment: pw.Alignment.centerRight,
                child: pw.Text(slotText(HorizontalSlot.right), style: style),
              ),
            ),
          ],
        ),
      );
    }

    pw.Widget? buildWatermarkOverlay(PdfPageFormat format) {
      if (logoAsWatermark) {
        return pw.Center(
          child: pw.Opacity(
            opacity: 0.14,
            child: pw.Image(
              pw.MemoryImage(logoBytes),
              width: format.width * 0.65,
              fit: pw.BoxFit.contain,
            ),
          ),
        );
      }
      if (wmText.isEmpty) return null;
      final wmDir = BidiUtils.inferDirection(wmText);
      return pw.Center(
        child: pw.Transform.rotate(
          angle: 0.68, // ~39° diagonal across the page
          child: pw.SizedBox(
            width: format.width * 0.92,
            child: pw.FittedBox(
              fit: pw.BoxFit.scaleDown,
              child: pw.Directionality(
                textDirection: wmDir == 'rtl'
                    ? pw.TextDirection.rtl
                    : pw.TextDirection.ltr,
                child: pw.Text(
                  wmText,
                  style: pw.TextStyle(
                    font: boldFont ?? regularFont,
                    fontSize: 78,
                    fontWeight: pw.FontWeight.bold,
                    color: const PdfColor(0.78, 0.80, 0.82), // Crisp faint light gray
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    for (var pi = 0; pi < pages.length; pi++) {
      final page = pages[pi];
      final hasExistingPageNum =
          page.blocks.any((b) => b.type == BlockType.pageNumber);
      final pageLineCount =
          page.blocks.fold<int>(0, (sum, b) => sum + b.lines.length);
      final pageTooDense =
          pageLineCount > 26 || page.blocks.any((b) => b.box.bottom > 0.89);
      final allowQrOnPage = fmt.smartReflowLayout && !pageTooDense;
      final pageFormat = configuredFormat;

      final pageDecoration = fmt.addPageBorder
          ? pw.BoxDecoration(
              border: pw.Border.all(color: borderColor, width: 1.5),
            )
          : null;
      final wmWidget = buildWatermarkOverlay(pageFormat);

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
                  if (wmWidget != null) pw.Positioned.fill(child: wmWidget),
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
                    child: buildFooterWidget(
                      pi + 1,
                      hasExistingPageNum,
                      allowQrOnPage: false,
                    ),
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
              buildBackground: (fmt.addPageBorder || wmWidget != null)
                  ? (_) => pw.FullPage(
                        ignoreMargins: true,
                        child: pw.Stack(
                          children: [
                            if (wmWidget != null)
                              pw.Positioned.fill(child: wmWidget),
                            if (fmt.addPageBorder)
                              pw.Container(
                                margin: pw.EdgeInsets.all(marginPt * 0.5),
                                decoration: pageDecoration,
                              ),
                          ],
                        ),
                      )
                  : null,
            ),
            header: (ctx) =>
                buildHeaderWidget(ctx.pageNumber) ?? pw.SizedBox.shrink(),
            footer: (ctx) => buildFooterWidget(
              ctx.pageNumber,
              hasExistingPageNum,
              allowQrOnPage: allowQrOnPage,
            ),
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

              if (block.type == BlockType.table && block.tableData != null) {
                final t = block.tableData!;
                final grid = List.generate(
                  t.rows,
                  (_) => List.filled(t.columns, ''),
                );
                for (final c in t.cells) {
                  if (c.row < t.rows && c.col < t.columns) {
                    grid[c.row][c.col] = c.text;
                  }
                }
                return pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 8),
                  child: pw.Directionality(
                    textDirection: t.columnDirection == 'ltr'
                        ? pw.TextDirection.ltr
                        : pw.TextDirection.rtl,
                    child: pw.Table(
                      border: pw.TableBorder.all(
                        color: PdfColors.grey400,
                        width: 0.6,
                      ),
                      children: [
                        for (var r = 0; r < grid.length; r++)
                          pw.TableRow(
                            decoration: pw.BoxDecoration(
                              color: r == 0
                                  ? const PdfColor.fromInt(0xFFE6F2F5)
                                  : (r.isOdd
                                      ? PdfColors.white
                                      : const PdfColor.fromInt(0xFFF8FAFC)),
                            ),
                            children: [
                              for (final cell in grid[r])
                                pw.Padding(
                                  padding: const pw.EdgeInsets.all(6),
                                  child: pw.Text(
                                    cell,
                                    style: pw.TextStyle(
                                      font: r == 0
                                          ? (boldFont ?? regularFont)
                                          : regularFont,
                                      fontSize: 10,
                                      fontWeight: r == 0
                                          ? pw.FontWeight.bold
                                          : pw.FontWeight.normal,
                                      color: r == 0 ? _headingAccent : null,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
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
              if (block.type == BlockType.listItem && text.isNotEmpty) {
                final marker = block.listInfo?.markerText ?? '•';
                if (!text.startsWith(marker)) {
                  text = '**$marker** $text';
                }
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
              final isCallout = block.type == BlockType.annotation;
              final styleHeading = isHeading && fmt.styleHeadingsColorUnderline;
              final activeHeadingColor = headingColor;
              final fontSize = switch (block.fontSizeClass) {
                FontSizeClass.title => 17.0,
                FontSizeClass.large => 14.5,
                FontSizeClass.small => 9.5,
                FontSizeClass.normal => isHeading ? 13.0 : 11.0,
              };

              final spans = RichMarkdownParser.parseInlineSpans(text);
              final richWidget = pw.Directionality(
                textDirection: block.direction == 'rtl'
                    ? pw.TextDirection.rtl
                    : pw.TextDirection.ltr,
                child: pw.RichText(
                  textAlign: (smartReflow &&
                          block.type == BlockType.paragraph &&
                          text.length > 45)
                      ? pw.TextAlign.justify
                      : (isHeading &&
                              block.fontSizeClass == FontSizeClass.title
                          ? pw.TextAlign.center
                          : pw.TextAlign.start),
                  text: pw.TextSpan(
                    children: spans.map((sp) {
                      final spanBold = isHeading || sp.isBold;
                      return pw.TextSpan(
                        text: sp.text,
                        style: pw.TextStyle(
                          font: spanBold
                              ? (boldFont ?? regularFont)
                              : regularFont,
                          fontSize: fontSize,
                          fontWeight: spanBold
                              ? pw.FontWeight.bold
                              : pw.FontWeight.normal,
                          color: styleHeading
                              ? activeHeadingColor
                              : (sp.isBold && !isHeading
                                  ? activeHeadingColor
                                  : null),
                          decoration: styleHeading
                              ? pw.TextDecoration.underline
                              : (sp.isStrike
                                  ? pw.TextDecoration.lineThrough
                                  : pw.TextDecoration.none),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              );

              if (isCallout) {
                return pw.Container(
                  margin: const pw.EdgeInsets.symmetric(vertical: 6),
                  padding: const pw.EdgeInsets.all(8),
                  decoration: const pw.BoxDecoration(
                    color: PdfColor.fromInt(0xFFEFF6FF),
                    border: pw.Border(
                      right: pw.BorderSide(
                        color: PdfColor.fromInt(0xFF0EA5E9),
                        width: 3,
                      ),
                    ),
                  ),
                  child: richWidget,
                );
              }

              return pw.Padding(
                padding: pw.EdgeInsets.only(
                  top: isHeading ? 8 : 0,
                  bottom: block.spaceAfterPt + 4,
                ),
                child: styleHeading
                    ? pw.Container(
                        padding: const pw.EdgeInsets.only(bottom: 3),
                        decoration: pw.BoxDecoration(
                          border: pw.Border(
                            bottom: pw.BorderSide(
                              color: headingColor,
                              width: block.fontSizeClass == FontSizeClass.title
                                  ? 1.4
                                  : 0.8,
                            ),
                          ),
                        ),
                        child: richWidget,
                      )
                    : richWidget,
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
                child: pw.Align(
                  alignment: pw.Alignment.centerLeft,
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

  /// Prepares a faint semi-transparent PNG copy of the user's custom logo to
  /// embed as a behind-text Word watermark.
  Future<Uint8List?> prepareLogoWatermarkPng(String logoPath) async {
    if (logoPath.isEmpty || !File(logoPath).existsSync()) return null;
    try {
      final bytes = await File(logoPath).readAsBytes();
      return compute(_fadeLogoForWatermarkIsolate, bytes);
    } catch (_) {
      return null;
    }
  }

  /// Renders a single large diagonal faint-gray transparent PNG watermark using
  /// bundled Amiri-Bold.ttf (100% proper Arabic shaping + English) so Microsoft
  /// Word Android, Word Desktop, Google Docs, and WPS all display it cleanly!
  Future<Uint8List?> renderDiagonalWatermarkPng(String watermarkText) async {
    final text = watermarkText.trim();
    if (text.isEmpty) return null;
    try {
      pw.Font? boldFont;
      try {
        final boldData = await rootBundle.load('assets/fonts/Amiri-Bold.ttf');
        boldFont = pw.Font.ttf(boldData);
      } catch (_) {}

      final dir = BidiUtils.inferDirection(text);
      final pdf = pw.Document();
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Container(
            color: PdfColors.white,
            alignment: pw.Alignment.center,
            child: pw.Transform.rotate(
              angle: 0.68,
              child: pw.SizedBox(
                width: PdfPageFormat.a4.width * 0.90,
                child: pw.FittedBox(
                  fit: pw.BoxFit.scaleDown,
                  child: pw.Directionality(
                    textDirection: dir == 'rtl'
                        ? pw.TextDirection.rtl
                        : pw.TextDirection.ltr,
                    child: pw.Text(
                      text,
                      style: pw.TextStyle(
                        font: boldFont,
                        fontSize: 84,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.black,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      final pdfBytes = await pdf.save();
      Uint8List? rawPng;
      await for (final raster in Printing.raster(pdfBytes, dpi: 110)) {
        rawPng = await raster.toPng();
        break;
      }
      if (rawPng == null) return null;
      return compute(_makeWatermarkTransparentIsolate, rawPng);
    } catch (_) {
      return null;
    }
  }

  /// Renders a crisp black-on-white QR Code PNG with proper quiet zone for Word (.docx) footers.
  Future<Uint8List?> renderQrCodePng(String data) async {
    final clean = data.trim();
    if (clean.isEmpty) return null;
    try {
      final pdf = pw.Document();
      pdf.addPage(
        pw.Page(
          pageFormat: const PdfPageFormat(200, 200),
          margin: const pw.EdgeInsets.all(16),
          build: (_) => pw.Center(
            child: pw.BarcodeWidget(
              barcode: pw.Barcode.qrCode(),
              data: clean,
              width: 168,
              height: 168,
              drawText: false,
            ),
          ),
        ),
      );
      final pdfBytes = await pdf.save();
      await for (final raster in Printing.raster(pdfBytes, dpi: 180)) {
        return await raster.toPng();
      }
      return null;
    } catch (_) {
      return null;
    }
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

/// Turns white background fully transparent (alpha=0) and dark text pixels into
/// faint light-gray semi-transparent ink so the watermark sits softly behind text.
Uint8List _makeWatermarkTransparentIsolate(Uint8List pngBytes) {
  final decoded = img.decodeImage(pngBytes);
  if (decoded == null) return pngBytes;

  final out = img.Image(
    width: decoded.width,
    height: decoded.height,
    numChannels: 4,
  );
  for (int y = 0; y < decoded.height; y++) {
    for (int x = 0; x < decoded.width; x++) {
      final p = decoded.getPixel(x, y);
      final lum = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b).round();
      if (lum > 240) {
        out.setPixelRgba(x, y, 255, 255, 255, 0);
      } else {
        // Faint light-gray with low alpha (~22% opacity) — readable, never blocks text
        final strength = ((255 - lum) / 255.0).clamp(0.0, 1.0);
        final alpha = (strength * 58).round().clamp(0, 62);
        out.setPixelRgba(x, y, 125, 130, 138, alpha);
      }
    }
  }
  return Uint8List.fromList(img.encodePng(out));
}

Uint8List _fadeLogoForWatermarkIsolate(Uint8List rawBytes) {
  final decoded = img.decodeImage(rawBytes);
  if (decoded == null) return rawBytes;
  final resized = decoded.width > 900
      ? img.copyResize(decoded, width: 900)
      : decoded;
  final out = img.Image(
    width: resized.width,
    height: resized.height,
    numChannels: 4,
  );
  for (int y = 0; y < resized.height; y++) {
    for (int x = 0; x < resized.width; x++) {
      final p = resized.getPixel(x, y);
      final origA = resized.numChannels >= 4 ? p.a.toDouble() : 255.0;
      final newA = (origA * 0.16).round().clamp(0, 50);
      out.setPixelRgba(x, y, p.r.toInt(), p.g.toInt(), p.b.toInt(), newA);
    }
  }
  return Uint8List.fromList(img.encodePng(out));
}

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

  // Cached Amiri fonts so repeated exports skip asset I/O and TTF parsing.
  static pw.Font? _cachedRegularFont;
  static pw.Font? _cachedBoldFont;

  static Future<(pw.Font?, pw.Font?)> _loadAmiriFonts() async {
    if (_cachedRegularFont != null && _cachedBoldFont != null) {
      return (_cachedRegularFont, _cachedBoldFont);
    }
    try {
      final regData = await rootBundle.load('assets/fonts/Amiri-Regular.ttf');
      _cachedRegularFont = pw.Font.ttf(regData);
      final boldData = await rootBundle.load('assets/fonts/Amiri-Bold.ttf');
      _cachedBoldFont = pw.Font.ttf(boldData);
    } catch (_) {}
    return (_cachedRegularFont, _cachedBoldFont);
  }

  /// Public helper returning the rendered PDF bytes for full-screen preview.
  Future<Uint8List> buildPdfBytes({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) =>
      _buildPdfBytes(
        documentTitle: documentTitle,
        pages: pages,
        options: options,
      );

  Future<Uint8List> _buildPdfBytes({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) async {
    final (regularFont, boldFont) = await _loadAmiriFonts();

    final fmt = options.formatting;
    final tpl = fmt.template;
    final smartReflow = fmt.smartReflowLayout;
    final baseBodyPt = fmt.bodyFontSizePt.clamp(6.0, 24.0);
    final rawSpacing = fmt.lineSpacing.clamp(0.5, 2.5);
    final lineSpacingPt = rawSpacing <= 0.5
        ? 0.0
        : (baseBodyPt * (rawSpacing - 0.5) * 0.75).clamp(0.0, 28.0);
    final nowStr = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());
    final headingColor = PdfColor.fromInt(
      int.tryParse('0xFF${fmt.headingColorHex}') ?? 0xFF0F4C5C,
    );
    final calloutBgColor = PdfColor.fromInt(
      int.tryParse('0xFF${tpl.calloutBgHex}') ?? 0xFFEFF6FF,
    );
    final calloutBarColor = PdfColor.fromInt(
      int.tryParse('0xFF${tpl.calloutBarHex}') ?? 0xFF0EA5E9,
    );
    final tableHeaderBgColor = PdfColor.fromInt(
      int.tryParse('0xFF${tpl.tableHeaderBgHex}') ?? 0xFFE6F2F5,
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
    final hasHeader = fmt.hasAnyHeaderText;
    final hasLogoFile = fmt.customLogoPath.isNotEmpty &&
        File(fmt.customLogoPath).existsSync();
    final logoBytes =
        hasLogoFile ? File(fmt.customLogoPath).readAsBytesSync() : null;
    final logoInHeader = logoBytes != null &&
        (fmt.customLogoPlacement == CustomLogoPlacement.topRight ||
            fmt.customLogoPlacement == CustomLogoPlacement.topCenter ||
            fmt.customLogoPlacement == CustomLogoPlacement.topLeft);
    final headerLogoOverflow = logoInHeader && fmt.isHeaderLogoOverflowActive;
    final logoAsWatermark = logoBytes != null &&
        fmt.customLogoPlacement == CustomLogoPlacement.watermark;

    final hasQrImageFile = fmt.hasFooterQrImage &&
        File(fmt.footerQrImagePath).existsSync();
    final qrImageBytes =
        hasQrImageFile ? File(fmt.footerQrImagePath).readAsBytesSync() : null;
    final hasAnyFooterQr = qrImageBytes != null ||
        (fmt.includeFooterQrCode && fmt.hasCustomFooterWebsite);

    final hasCoverImageFile = fmt.includeCoverPage &&
        fmt.coverImagePath.isNotEmpty &&
        File(fmt.coverImagePath).existsSync();
    final coverImageBytes =
        hasCoverImageFile ? File(fmt.coverImagePath).readAsBytesSync() : null;
    final hasCoverPage = fmt.includeCoverPage &&
        (coverImageBytes != null ||
            fmt.coverTitle.trim().isNotEmpty ||
            fmt.coverSubtitle.trim().isNotEmpty);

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

    if (hasCoverPage) {
      _addCoverPage(
        pdf: pdf,
        pageFormat: configuredFormat,
        fmt: fmt,
        coverImageBytes: coverImageBytes,
        regularFont: regularFont,
        boldFont: boldFont,
        headingColor: headingColor,
        borderColor: borderColor,
        marginPt: marginPt,
      );
    }

    int paragraphCounter = 0;
    final int pageNumOffset = hasCoverPage ? 1 : 0;

    pw.Widget? buildHeaderWidget(int rawPageNumber) {
      final contentPageNumber = rawPageNumber - pageNumOffset;
      final showHeaderText = hasHeader &&
          !(fmt.headerMode == PageHeaderMode.firstPageOnly &&
              contentPageNumber != 1);
      final showDateTime = fmt.includeDateTimeFooter;
      final showInlineLogo = logoInHeader && !headerLogoOverflow;
      if (!showHeaderText && !showInlineLogo && !showDateTime) return null;

      final HorizontalSlot? inlineLogoSlot = showInlineLogo
          ? switch (fmt.customLogoPlacement) {
              CustomLogoPlacement.topRight => HorizontalSlot.right,
              CustomLogoPlacement.topLeft => HorizontalSlot.left,
              _ => HorizontalSlot.center,
            }
          : null;

      pw.Widget buildSlotColumn(HorizontalSlot slot) {
        final crossAlign = switch (slot) {
          HorizontalSlot.left => pw.CrossAxisAlignment.start,
          HorizontalSlot.center => pw.CrossAxisAlignment.center,
          HorizontalSlot.right => pw.CrossAxisAlignment.end,
        };
        final items = <pw.Widget>[];
        if (showDateTime && fmt.dateTimeAlignment == slot) {
          items.add(
            pw.Text(
              nowStr,
              style: pw.TextStyle(
                font: regularFont,
                fontSize: 8,
                color: _footerGrey,
              ),
            ),
          );
        }
        if (inlineLogoSlot == slot && logoBytes != null) {
          items.add(
            pw.Image(
              pw.MemoryImage(logoBytes),
              height: fmt.headerLogoSizeMm.clamp(10.0, 18.0) * PdfPageFormat.mm,
              fit: pw.BoxFit.contain,
            ),
          );
        }
        if (showHeaderText) {
          final txt = fmt.headerTextForSlot(slot);
          if (txt.isNotEmpty) {
            final dir = BidiUtils.inferDirection(txt);
            items.add(
              pw.Padding(
                padding: pw.EdgeInsets.only(top: inlineLogoSlot == slot ? 3 : 0),
                child: pw.Directionality(
                  textDirection: dir == 'rtl'
                      ? pw.TextDirection.rtl
                      : pw.TextDirection.ltr,
                  child: pw.Text(
                    txt,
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
        }
        final boxAlign = switch (slot) {
          HorizontalSlot.left => pw.Alignment.centerLeft,
          HorizontalSlot.center => pw.Alignment.center,
          HorizontalSlot.right => pw.Alignment.centerRight,
        };
        return pw.Align(
          alignment: boxAlign,
          child: pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            crossAxisAlignment: crossAlign,
            children: items,
          ),
        );
      }

      return pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 4),
        margin: const pw.EdgeInsets.only(bottom: 8),
        child: pw.Directionality(
          textDirection: pw.TextDirection.ltr,
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Expanded(flex: 35, child: buildSlotColumn(HorizontalSlot.left)),
              pw.Expanded(flex: 30, child: buildSlotColumn(HorizontalSlot.center)),
              pw.Expanded(flex: 35, child: buildSlotColumn(HorizontalSlot.right)),
            ],
          ),
        ),
      );
    }

    pw.Widget buildQrVisual(double sizePt) {
      if (qrImageBytes != null) {
        return pw.Image(
          pw.MemoryImage(qrImageBytes),
          width: sizePt,
          height: sizePt,
          fit: pw.BoxFit.contain,
        );
      }
      return pw.BarcodeWidget(
        barcode: pw.Barcode.qrCode(),
        data: fmt.customFooterWebsite.trim(),
        width: sizePt,
        height: sizePt,
        drawText: false,
      );
    }

    pw.Widget buildFooterWidget(
      int rawPageNumber,
      bool hasExistingPageNum, {
      required bool allowQrOverflowOnPage,
    }) {
      final displayPageNumber = rawPageNumber - pageNumOffset;
      final style = pw.TextStyle(
        font: regularFont,
        fontSize: 8,
        color: _footerGrey,
      );
      final qrOverflowHere =
          hasAnyFooterQr && fmt.isFooterQrOverflowActive && allowQrOverflowOnPage;
      final showInlineQr = hasAnyFooterQr && !qrOverflowHere;
      final website = fmt.customFooterWebsite.trim();

      pw.Widget buildFooterSlot(HorizontalSlot slot) {
        final crossAlign = switch (slot) {
          HorizontalSlot.left => pw.CrossAxisAlignment.start,
          HorizontalSlot.center => pw.CrossAxisAlignment.center,
          HorizontalSlot.right => pw.CrossAxisAlignment.end,
        };
        final textAlign = switch (slot) {
          HorizontalSlot.left => pw.TextAlign.left,
          HorizontalSlot.center => pw.TextAlign.center,
          HorizontalSlot.right => pw.TextAlign.right,
        };
        final children = <pw.Widget>[];

        if (showInlineQr && fmt.footerQrAlignment == slot) {
          final sizePt =
              fmt.footerQrSizeMm.clamp(10.0, 14.0) * PdfPageFormat.mm;
          children.add(buildQrVisual(sizePt));
          children.add(pw.SizedBox(height: 1.5));
        }

        final customTxt = fmt.footerTextForSlot(slot);
        if (customTxt.isNotEmpty) {
          final dir = BidiUtils.inferDirection(customTxt);
          children.add(
            pw.Directionality(
              textDirection:
                  dir == 'rtl' ? pw.TextDirection.rtl : pw.TextDirection.ltr,
              child: pw.Text(
                customTxt,
                textAlign: textAlign,
                style: pw.TextStyle(
                  font: regularFont,
                  fontSize: 8,
                  color: const PdfColor.fromInt(0xFF475569),
                ),
              ),
            ),
          );
        }

        if (fmt.hasCustomFooterWebsite && fmt.footerWebsiteAlignment == slot) {
          children.add(
            pw.Text(
              website,
              textAlign: textAlign,
              style: pw.TextStyle(
                font: regularFont,
                fontSize: 7.5,
                color: const PdfColor.fromInt(0xFF1D4ED8),
              ),
            ),
          );
        }

        final metaParts = <String>[];
        if (fmt.footerAlignment == slot) {
          metaParts.add(ExportFormattingOptions.mandatoryFooterText);
        }
        if (fmt.autoNumberPages &&
            !hasExistingPageNum &&
            fmt.pageNumberAlignment == slot) {
          metaParts.add('$displayPageNumber');
        }
        if (metaParts.isNotEmpty) {
          children.add(
            pw.Text(
              metaParts.join('  |  '),
              textAlign: textAlign,
              style: style,
            ),
          );
        }

        final boxAlign = switch (slot) {
          HorizontalSlot.left => pw.Alignment.centerLeft,
          HorizontalSlot.center => pw.Alignment.center,
          HorizontalSlot.right => pw.Alignment.centerRight,
        };
        return pw.Align(
          alignment: boxAlign,
          child: pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            crossAxisAlignment: crossAlign,
            children: children,
          ),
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
        child: pw.Directionality(
          textDirection: pw.TextDirection.ltr,
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Expanded(flex: 35, child: buildFooterSlot(HorizontalSlot.left)),
              pw.Expanded(flex: 30, child: buildFooterSlot(HorizontalSlot.center)),
              pw.Expanded(flex: 35, child: buildFooterSlot(HorizontalSlot.right)),
            ],
          ),
        ),
      );
    }

    pw.Widget? buildOverflowHeaderLogoOverlay(
      PdfPageFormat format, {
      bool insideBorder = false,
    }) {
      if (!headerLogoOverflow || logoBytes == null) return null;
      final hPt = fmt.headerLogoSizeMm.clamp(16.0, 45.0) * PdfPageFormat.mm;
      final topPt = (fmt.addPageBorder && !insideBorder)
          ? (marginPt * 0.5) + 3.5 * PdfPageFormat.mm
          : 4 * PdfPageFormat.mm;
      return pw.Positioned(
        top: topPt,
        left: 0,
        right: 0,
        child: pw.Center(
          child: pw.Image(
            pw.MemoryImage(logoBytes),
            height: hPt,
            fit: pw.BoxFit.contain,
          ),
        ),
      );
    }

    pw.Widget? buildOverflowFooterQrOverlay(
      PdfPageFormat format, {
      required bool allowQrOverflowOnPage,
    }) {
      if (!hasAnyFooterQr ||
          !fmt.isFooterQrOverflowActive ||
          !allowQrOverflowOnPage) {
        return null;
      }
      final qrPt = fmt.footerQrSizeMm.clamp(12.0, 28.0) * PdfPageFormat.mm;
      final bottomPt = 5 * PdfPageFormat.mm;
      final qrEdgePt =
          (marginPt < 8 * PdfPageFormat.mm) ? marginPt : 8 * PdfPageFormat.mm;
      return switch (fmt.footerQrAlignment) {
        HorizontalSlot.right => pw.Positioned(
            right: qrEdgePt,
            bottom: bottomPt,
            child: buildQrVisual(qrPt),
          ),
        HorizontalSlot.left => pw.Positioned(
            left: qrEdgePt,
            bottom: bottomPt,
            child: buildQrVisual(qrPt),
          ),
        HorizontalSlot.center => pw.Positioned(
            left: 0,
            right: 0,
            bottom: bottomPt,
            child: pw.Center(child: buildQrVisual(qrPt)),
          ),
      };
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
      final overflowLogoWidget = buildOverflowHeaderLogoOverlay(
        pageFormat,
        insideBorder: !smartReflow && options.mode == ExportLayoutMode.exactPosition,
      );
      final overflowQrWidget = buildOverflowFooterQrOverlay(
        pageFormat,
        allowQrOverflowOnPage: allowQrOnPage,
      );

      if (!smartReflow && options.mode == ExportLayoutMode.exactPosition) {
        final headerWidget = buildHeaderWidget(pi + 1 + pageNumOffset);
        pdf.addPage(
          pw.Page(
            pageFormat: pageFormat,
            margin: pw.EdgeInsets.all(marginPt * 0.5),
            build: (ctx) => pw.Container(
              decoration: pageDecoration,
              child: pw.Stack(
                children: [
                  if (wmWidget != null) pw.Positioned.fill(child: wmWidget),
                  if (overflowLogoWidget != null) overflowLogoWidget,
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
                            textAlign: block.direction == 'rtl'
                                ? pw.TextAlign.right
                                : pw.TextAlign.left,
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
                      pi + 1 + pageNumOffset,
                      hasExistingPageNum,
                      allowQrOverflowOnPage: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      } else {
        final hasBgLayer = fmt.addPageBorder ||
            wmWidget != null ||
            overflowLogoWidget != null ||
            overflowQrWidget != null;
        pdf.addPage(
          pw.MultiPage(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            pageTheme: pw.PageTheme(
              pageFormat: pageFormat,
              margin: pw.EdgeInsets.all(marginPt),
              theme: theme,
              buildBackground: hasBgLayer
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
                            if (overflowLogoWidget != null) overflowLogoWidget,
                            if (overflowQrWidget != null) overflowQrWidget,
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
              allowQrOverflowOnPage: allowQrOnPage,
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
                                  ? tableHeaderBgColor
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
                                      fontSize: (baseBodyPt - 1.0).clamp(8.0, 14.0),
                                      fontWeight: r == 0
                                          ? pw.FontWeight.bold
                                          : pw.FontWeight.normal,
                                      color: r == 0 ? headingColor : null,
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
              final isTitle =
                  isHeading && block.fontSizeClass == FontSizeClass.title;
              final isCallout = block.type == BlockType.annotation;
              final useTitleBanner = isTitle && tpl.useTitleBanner;
              final styleHeading =
                  isHeading && fmt.styleHeadingsColorUnderline && !useTitleBanner;
              final activeHeadingColor = headingColor;
              final fontSize = switch (block.fontSizeClass) {
                FontSizeClass.title => baseBodyPt * 1.55,
                FontSizeClass.large => baseBodyPt * 1.32,
                FontSizeClass.small => baseBodyPt * 0.86,
                FontSizeClass.normal =>
                  isHeading ? baseBodyPt * 1.18 : baseBodyPt,
              };

              final inferredDir = BidiUtils.inferDirection(
                text,
                fallback: block.direction == 'ltr' ? 'ltr' : 'rtl',
              );
              final isRtl = inferredDir == 'rtl';
              final textAlign = isTitle
                  ? switch (fmt.titleAlignment) {
                      HorizontalSlot.left => pw.TextAlign.left,
                      HorizontalSlot.center => pw.TextAlign.center,
                      HorizontalSlot.right => pw.TextAlign.right,
                    }
                  : (isRtl ? pw.TextAlign.right : pw.TextAlign.left);
              final textDir = isRtl
                  ? pw.TextDirection.rtl
                  : pw.TextDirection.ltr;

              // Fast path: skip RichMarkdown regex parsing & RichText when plain
              final hasInlineMd =
                  text.contains('**') || text.contains('~~');
              final pw.Widget textContent;
              if (!hasInlineMd) {
                textContent = pw.Text(
                  text,
                  textAlign: textAlign,
                  style: pw.TextStyle(
                    font: isHeading ? (boldFont ?? regularFont) : regularFont,
                    fontSize: fontSize,
                    lineSpacing: lineSpacingPt,
                    fontWeight:
                        isHeading ? pw.FontWeight.bold : pw.FontWeight.normal,
                    color: useTitleBanner
                        ? PdfColors.white
                        : (styleHeading ? activeHeadingColor : null),
                    decoration: styleHeading
                        ? pw.TextDecoration.underline
                        : pw.TextDecoration.none,
                  ),
                );
              } else {
                final spans = RichMarkdownParser.parseInlineSpans(text);
                textContent = pw.RichText(
                  textAlign: textAlign,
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
                          lineSpacing: lineSpacingPt,
                          fontWeight: spanBold
                              ? pw.FontWeight.bold
                              : pw.FontWeight.normal,
                          color: useTitleBanner
                              ? PdfColors.white
                              : (styleHeading
                                  ? activeHeadingColor
                                  : (sp.isBold && !isHeading
                                      ? activeHeadingColor
                                      : null)),
                          decoration: styleHeading
                              ? pw.TextDecoration.underline
                              : (sp.isStrike
                                  ? pw.TextDecoration.lineThrough
                                  : pw.TextDecoration.none),
                        ),
                      );
                    }).toList(),
                  ),
                );
              }

              final richWidget = pw.SizedBox(
                width: double.infinity,
                child: pw.Directionality(
                  textDirection: textDir,
                  child: textContent,
                ),
              );

              if (useTitleBanner) {
                return pw.Container(
                  width: double.infinity,
                  margin: const pw.EdgeInsets.only(top: 6, bottom: 10),
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: pw.BoxDecoration(
                    color: headingColor,
                    borderRadius: pw.BorderRadius.circular(6),
                  ),
                  child: richWidget,
                );
              }

              if (isCallout && tpl.showCalloutBox) {
                return pw.Container(
                  margin: const pw.EdgeInsets.symmetric(vertical: 6),
                  padding: const pw.EdgeInsets.all(8),
                  decoration: pw.BoxDecoration(
                    color: calloutBgColor,
                    border: pw.Border(
                      right: pw.BorderSide(
                        color: calloutBarColor,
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
                              width: isTitle ? 1.4 : 0.8,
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

  void _addCoverPage({
    required pw.Document pdf,
    required PdfPageFormat pageFormat,
    required ExportFormattingOptions fmt,
    required Uint8List? coverImageBytes,
    required pw.Font? regularFont,
    required pw.Font? boldFont,
    required PdfColor headingColor,
    required PdfColor borderColor,
    required double marginPt,
  }) {
    final title = fmt.coverTitle.trim();
    final subtitle = fmt.coverSubtitle.trim();
    final hasText = title.isNotEmpty || subtitle.isNotEmpty;
    final isFullPageImg = coverImageBytes != null && fmt.coverImageFullPage;

    pdf.addPage(
      pw.Page(
        pageFormat: pageFormat,
        margin: isFullPageImg ? pw.EdgeInsets.zero : pw.EdgeInsets.all(marginPt),
        build: (_) {
          if (isFullPageImg && coverImageBytes != null) {
            return pw.Stack(
              children: [
                pw.Positioned.fill(
                  child: pw.Image(
                    pw.MemoryImage(coverImageBytes),
                    fit: pw.BoxFit.cover,
                  ),
                ),
                if (hasText)
                  pw.Positioned(
                    left: 24,
                    right: 24,
                    bottom: 48,
                    child: pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 14,
                      ),
                      decoration: pw.BoxDecoration(
                        color: const PdfColor(1, 1, 1, 0.86),
                        borderRadius: pw.BorderRadius.circular(10),
                      ),
                      child: pw.Column(
                        mainAxisSize: pw.MainAxisSize.min,
                        children: [
                          if (title.isNotEmpty)
                            pw.Directionality(
                              textDirection: BidiUtils.inferDirection(title) == 'rtl'
                                  ? pw.TextDirection.rtl
                                  : pw.TextDirection.ltr,
                              child: pw.Text(
                                title,
                                textAlign: pw.TextAlign.center,
                                style: pw.TextStyle(
                                  font: boldFont ?? regularFont,
                                  fontSize: 22,
                                  fontWeight: pw.FontWeight.bold,
                                  color: headingColor,
                                ),
                              ),
                            ),
                          if (subtitle.isNotEmpty) ...[
                            pw.SizedBox(height: 6),
                            pw.Directionality(
                              textDirection:
                                  BidiUtils.inferDirection(subtitle) == 'rtl'
                                      ? pw.TextDirection.rtl
                                      : pw.TextDirection.ltr,
                              child: pw.Text(
                                subtitle,
                                textAlign: pw.TextAlign.center,
                                style: pw.TextStyle(
                                  font: regularFont,
                                  fontSize: 13,
                                  color: const PdfColor.fromInt(0xFF334155),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                pw.Positioned(
                  left: 12,
                  bottom: 6,
                  child: pw.Text(
                    ExportFormattingOptions.mandatoryFooterText,
                    style: pw.TextStyle(
                      font: regularFont,
                      fontSize: 7,
                      color: const PdfColor(0.55, 0.55, 0.55, 0.75),
                    ),
                  ),
                ),
              ],
            );
          }

          return pw.Container(
            decoration: fmt.addPageBorder
                ? pw.BoxDecoration(
                    border: pw.Border.all(color: borderColor, width: 1.5),
                  )
                : null,
            padding: const pw.EdgeInsets.all(20),
            child: pw.Stack(
              children: [
                pw.Center(
                  child: pw.Column(
                    mainAxisSize: pw.MainAxisSize.min,
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      if (coverImageBytes != null) ...[
                        pw.Image(
                          pw.MemoryImage(coverImageBytes),
                          height: pageFormat.height * 0.48,
                          fit: pw.BoxFit.contain,
                        ),
                        pw.SizedBox(height: 22),
                      ],
                      if (title.isNotEmpty)
                        pw.Directionality(
                          textDirection: BidiUtils.inferDirection(title) == 'rtl'
                              ? pw.TextDirection.rtl
                              : pw.TextDirection.ltr,
                          child: pw.Text(
                            title,
                            textAlign: pw.TextAlign.center,
                            style: pw.TextStyle(
                              font: boldFont ?? regularFont,
                              fontSize: 24,
                              fontWeight: pw.FontWeight.bold,
                              color: headingColor,
                            ),
                          ),
                        ),
                      if (subtitle.isNotEmpty) ...[
                        pw.SizedBox(height: 10),
                        pw.Directionality(
                          textDirection:
                              BidiUtils.inferDirection(subtitle) == 'rtl'
                                  ? pw.TextDirection.rtl
                                  : pw.TextDirection.ltr,
                          child: pw.Text(
                            subtitle,
                            textAlign: pw.TextAlign.center,
                            style: pw.TextStyle(
                              font: regularFont,
                              fontSize: 14,
                              color: const PdfColor.fromInt(0xFF475569),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                pw.Positioned(
                  left: 0,
                  bottom: 0,
                  child: pw.Text(
                    ExportFormattingOptions.mandatoryFooterText,
                    style: pw.TextStyle(
                      font: regularFont,
                      fontSize: 7.5,
                      color: _footerGrey,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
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

    if (fmt.hasCoverContent) {
      final coverBytes = (fmt.coverImagePath.isNotEmpty &&
              File(fmt.coverImagePath).existsSync())
          ? File(fmt.coverImagePath).readAsBytesSync()
          : null;
      _addCoverPage(
        pdf: pdf,
        pageFormat: pageFormat,
        fmt: fmt,
        coverImageBytes: coverBytes,
        regularFont: regularFont,
        boldFont: regularFont,
        headingColor: PdfColor.fromInt(
          int.tryParse('0xFF${fmt.headingColorHex}') ?? 0xFF0F4C5C,
        ),
        borderColor: PdfColor.fromInt(
          int.tryParse('0xFF${fmt.pageBorderColorHex}') ?? 0xFF0F4C5C,
        ),
        marginPt: fmt.marginMm * PdfPageFormat.mm,
      );
    }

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

  /// Exports raw captured/imported page images directly into a multi-page PDF
  /// without OCR, digitization, or layout formatting.
  Future<File> exportRawImagesPdf({
    required String documentTitle,
    required List<String> imagePaths,
    String? directPdfPath,
  }) async {
    final safeName =
        documentTitle.replaceAll(RegExp(r'[^\w\u0600-\u06FF-]+'), '_');
    final dir = await getApplicationDocumentsDirectory();
    final outFile = File(
      '${dir.path}/${safeName}_raw_${DateTime.now().millisecondsSinceEpoch}.pdf',
    );

    if (directPdfPath != null && File(directPdfPath).existsSync()) {
      return File(directPdfPath).copy(outFile.path);
    }

    final (regularFont, _) = await _loadAmiriFonts();
    final pdf = pw.Document(
      title: documentTitle,
      author: ExportFormattingOptions.mandatoryFooterText,
    );

    int addedPages = 0;
    for (final path in imagePaths) {
      if (path.toLowerCase().endsWith('.pdf')) continue;
      final imgFile = File(path);
      if (!imgFile.existsSync()) continue;
      final rawBytes = await imgFile.readAsBytes();
      if (rawBytes.isEmpty) continue;

      final memImage = pw.MemoryImage(rawBytes);
      final isLandscape = memImage.width != null &&
          memImage.height != null &&
          memImage.width! > memImage.height!;
      final pageFormat =
          isLandscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;

      pdf.addPage(
        pw.Page(
          pageFormat: pageFormat,
          margin: const pw.EdgeInsets.all(8),
          build: (_) => pw.Column(
            children: [
              pw.Expanded(
                child: pw.Center(
                  child: pw.Image(memImage, fit: pw.BoxFit.contain),
                ),
              ),
              pw.SizedBox(height: 3),
              pw.Align(
                alignment: pw.Alignment.centerLeft,
                child: pw.Text(
                  ExportFormattingOptions.mandatoryFooterText,
                  style: pw.TextStyle(
                    font: regularFont,
                    fontSize: 7.5,
                    color: _footerGrey,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      addedPages++;
    }

    if (addedPages == 0) {
      throw StateError('لا توجد صور صالحة لتصديرها كملف PDF.');
    }

    final bytes = await pdf.save();
    await outFile.writeAsBytes(bytes, flush: true);
    return outFile;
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

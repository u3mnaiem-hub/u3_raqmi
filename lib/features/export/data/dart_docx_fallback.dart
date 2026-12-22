import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';

import '../../../core/utils/bidi_utils.dart';
import '../../../core/utils/rich_markdown_parser.dart';
import '../../documents/domain/models/layout_models.dart';
import '../domain/export_options.dart';

/// Full offline Dart DOCX generator with solid OOXML RTL/bidi support:
/// - Paper sizes (A4 default, A5, Letter, Legal) & Portrait/Landscape orientation
/// - Custom margins & footer height
/// - Optional Header (first page only or all pages)
/// - Smart reflow vs Original layout
/// - Optional embedded source images (figures/drawings/signatures/stamps) or text-only
/// - Optional colored/underlined headings, paragraph numbers/bullets, page borders,
///   auto page numbers, date/time footer, and mandatory "U3M degitizer app" footer.
class DartDocxFallback {
  static const double _mmToTwips = 56.6929;
  static const int _emuPerMm = 36000;

  static final RegExp _sentenceEndRe = RegExp(r'[.!؟?։:؛]\s*$');

  List<OcrBlock> _reflowBlocksForA4(List<OcrBlock> blocks) {
    final result = <OcrBlock>[];
    for (final block in blocks) {
      if (block.type == BlockType.paragraph &&
          result.isNotEmpty &&
          result.last.type == BlockType.paragraph &&
          result.last.direction == block.direction) {
        final prevText = _joinLinesCleanly(result.last.lines);
        final currText = _joinLinesCleanly(block.lines);
        if (prevText.isNotEmpty &&
            currText.isNotEmpty &&
            !_sentenceEndRe.hasMatch(prevText)) {
          final mergedText = '$prevText $currText';
          result[result.length - 1] = result.last.copyWith(
            lines: [
              OcrLine(
                text: mergedText,
                box: result.last.box,
                direction: result.last.direction,
              ),
            ],
          );
          continue;
        }
      }
      result.add(block);
    }
    return result;
  }

  String _joinLinesCleanly(List<OcrLine> lines) {
    final raw = lines
        .map((l) => l.text.trim())
        .where((t) => t.isNotEmpty)
        .join(' ');
    return raw.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  Uint8List generateMinimalDocx({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
    Uint8List? watermarkPngBytes,
    Uint8List? headerLogoPngBytes,
    Uint8List? footerQrPngBytes,
  }) {
    final archive = Archive();
    final fmt = options.formatting;

    final hasExistingPageNumbers = pages.any(
      (p) => p.blocks.any((b) => b.type == BlockType.pageNumber),
    );
    final hasHeaderText =
        fmt.headerMode != PageHeaderMode.none && fmt.headerText.trim().isNotEmpty;
    final hasHeaderLogo = headerLogoPngBytes != null &&
        headerLogoPngBytes.isNotEmpty &&
        (fmt.customLogoPlacement == CustomLogoPlacement.topRight ||
            fmt.customLogoPlacement == CustomLogoPlacement.topCenter ||
            fmt.customLogoPlacement == CustomLogoPlacement.topLeft);
    final hasLogoWatermark = watermarkPngBytes != null &&
        watermarkPngBytes.isNotEmpty &&
        fmt.customLogoPlacement == CustomLogoPlacement.watermark;
    final hasTextWatermark = fmt.watermarkText.trim().isNotEmpty;
    final hasWatermark = hasLogoWatermark || hasTextWatermark;
    final hasWatermarkPng = hasWatermark &&
        watermarkPngBytes != null &&
        watermarkPngBytes.isNotEmpty;
    final hasDateTimeHeader = fmt.includeDateTimeFooter;
    // Layout-safety guard: omit QR if page is in Original Layout mode or too dense
    // so it NEVER overflows or ruins the original page layout!
    final anyPageTooDense = pages.any((p) {
      final lineCount = p.blocks.fold<int>(0, (sum, b) => sum + b.lines.length);
      final reachesVeryBottom = p.blocks.any((b) => b.box.bottom > 0.89);
      return lineCount > 26 || reachesVeryBottom;
    });
    final allowQrSafely = fmt.smartReflowLayout && !anyPageTooDense;
    final hasFooterQr = fmt.hasFooterQrCode &&
        allowQrSafely &&
        footerQrPngBytes != null &&
        footerQrPngBytes.isNotEmpty;
    final hasHeaderPart =
        hasHeaderText || hasWatermark || hasHeaderLogo || hasDateTimeHeader;

    final mediaFiles = <String, Uint8List>{};
    final mediaRelIds = <String, String>{}; // path -> rId

    final documentXml = _buildDocumentXml(
      pages: pages,
      options: options,
      hasHeaderText: hasHeaderText || hasHeaderLogo || hasDateTimeHeader,
      hasWatermark: hasWatermark,
      hasFooterQr: hasFooterQr,
      mediaFiles: mediaFiles,
      mediaRelIds: mediaRelIds,
    );

    archive.addFile(
      _xmlFile(
        '[Content_Types].xml',
        _buildContentTypesXml(
          hasHeader: hasHeaderPart,
          hasPngMedia: mediaFiles.isNotEmpty ||
              hasWatermarkPng ||
              hasHeaderLogo ||
              hasFooterQr,
        ),
      ),
    );
    archive.addFile(_xmlFile('_rels/.rels', _rootRelsXml));
    archive.addFile(
      _xmlFile(
        'word/_rels/document.xml.rels',
        _buildDocumentRelsXml(
          hasHeader: hasHeaderPart,
          mediaRelIds: mediaRelIds,
        ),
      ),
    );
    if (hasFooterQr) {
      archive.addFile(
        ArchiveFile(
          'word/media/footer_qr.png',
          footerQrPngBytes.length,
          footerQrPngBytes,
        ),
      );
      archive.addFile(
        _xmlFile(
          'word/_rels/footer1.xml.rels',
          _buildHeaderRelsXml({'rIdFooterQr': 'media/footer_qr.png'}),
        ),
      );
    }
    archive.addFile(
      _xmlFile(
        'word/footer1.xml',
        _buildFooterXml(
          options: options,
          includeAutoPageNumber: fmt.autoNumberPages && !hasExistingPageNumbers,
          hasFooterQr: hasFooterQr,
        ),
      ),
    );
    archive.addFile(_xmlFile('word/settings.xml', _settingsXml));
    archive.addFile(_xmlFile('word/styles.xml', _stylesXml));
    if (hasHeaderPart) {
      final hdrRels = <String, String>{};
      if (hasWatermarkPng) {
        archive.addFile(
          ArchiveFile(
            'word/media/watermark.png',
            watermarkPngBytes.length,
            watermarkPngBytes,
          ),
        );
        hdrRels['rIdWm1'] = 'media/watermark.png';
      }
      if (hasHeaderLogo) {
        archive.addFile(
          ArchiveFile(
            'word/media/header_logo.png',
            headerLogoPngBytes.length,
            headerLogoPngBytes,
          ),
        );
        hdrRels['rIdLogo1'] = 'media/header_logo.png';
      }
      if (hdrRels.isNotEmpty) {
        archive.addFile(
          _xmlFile(
            'word/_rels/header1.xml.rels',
            _buildHeaderRelsXml(hdrRels),
          ),
        );
      }
      archive.addFile(
        _xmlFile(
          'word/header1.xml',
          _buildHeaderXml(
            options: options,
            includeHeaderText: hasHeaderText,
            includeHeaderLogo: hasHeaderLogo,
            includeDateTimeHeader: hasDateTimeHeader,
            includeWatermark: hasWatermark,
            useDrawingMlWatermarkPng: hasWatermarkPng,
          ),
        ),
      );
    }
    for (final entry in mediaFiles.entries) {
      archive.addFile(
        ArchiveFile(entry.key, entry.value.length, entry.value),
      );
    }
    archive.addFile(_xmlFile('word/document.xml', documentXml));

    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded ?? const []);
  }

  ArchiveFile _xmlFile(String path, String xml) {
    final bytes = utf8.encode(xml);
    return ArchiveFile(path, bytes.length, bytes);
  }

  String _buildHeaderXml({
    required ExportOptions options,
    required bool includeHeaderText,
    bool includeHeaderLogo = false,
    bool includeDateTimeHeader = false,
    required bool includeWatermark,
    bool useDrawingMlWatermarkPng = false,
  }) {
    final fmt = options.formatting;
    final text = fmt.headerText.trim();
    final dir = BidiUtils.inferDirection(text);
    final isRtl = dir == 'rtl';
    final headingColor = fmt.headingColorHex;
    final wm = _esc(fmt.watermarkText.trim());
    final wmFont = _esc(options.arabicFontFamily);
    final (wMm, hMm) = fmt.resolvedPageSizeMm;
    final wmCx = (wMm * 0.85 * _emuPerMm).round();
    final wmCy = (hMm * 0.85 * _emuPerMm).round();

    final sb = StringBuffer();
    if (includeDateTimeHeader) {
      final nowStr = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());
      final dtJc = switch (fmt.dateTimeAlignment) {
        HorizontalSlot.right => 'right',
        HorizontalSlot.center => 'center',
        HorizontalSlot.left => 'left',
      };
      sb.write(
        '<w:p><w:pPr><w:jc w:val="$dtJc"/><w:spacing w:before="0" w:after="40"/></w:pPr>'
        '<w:r><w:rPr>'
        '<w:rFonts w:ascii="$wmFont" w:hAnsi="$wmFont" w:cs="$wmFont"/>'
        '<w:color w:val="666666"/><w:sz w:val="16"/><w:szCs w:val="16"/>'
        '</w:rPr><w:t xml:space="preserve">${_esc(nowStr)}</w:t></w:r></w:p>',
      );
    }
    if (includeHeaderLogo) {
      final logoJc = switch (fmt.customLogoPlacement) {
        CustomLogoPlacement.topRight => 'right',
        CustomLogoPlacement.topLeft => 'left',
        _ => 'center',
      };
      final logoCx = (26 * _emuPerMm).round();
      final logoCy = (14 * _emuPerMm).round();
      sb.write('''
  <w:p><w:pPr><w:jc w:val="$logoJc"/></w:pPr><w:r><w:drawing>
    <wp:inline distT="0" distB="0" distL="0" distR="0">
      <wp:extent cx="$logoCx" cy="$logoCy"/>
      <wp:docPr id="902" name="HeaderLogo"/>
      <a:graphic>
        <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">
          <pic:pic>
            <pic:nvPicPr><pic:cNvPr id="902" name="header_logo.png"/><pic:cNvPicPr/></pic:nvPicPr>
            <pic:blipFill><a:blip r:embed="rIdLogo1"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
            <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$logoCx" cy="$logoCy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>
          </pic:pic>
        </a:graphicData>
      </a:graphic>
    </wp:inline>
  </w:drawing></w:r></w:p>''');
    }
    if (includeHeaderText && text.isNotEmpty) {
      sb.write(
        '<w:p><w:pPr>${isRtl ? '<w:bidi/>' : ''}<w:jc w:val="center"/>'
        '<w:pBdr><w:bottom w:val="single" w:sz="4" w:space="4" w:color="CCCCCC"/></w:pBdr></w:pPr>'
        '${_buildRunsXml(text, dir, options, 20, isBold: true, isStrike: false, hexColor: headingColor)}'
        '</w:p>',
      );
    }

    if (includeWatermark && (useDrawingMlWatermarkPng || wm.isNotEmpty)) {
      if (useDrawingMlWatermarkPng) {
        // Universal DrawingML behind-text PNG watermark — renders cleanly on
        // Microsoft Word Android, Word Desktop, Google Docs, and WPS Office!
        sb.write('''
  <w:p>
    <w:r>
      <w:drawing>
        <wp:anchor distT="0" distB="0" distL="0" distR="0" simplePos="0" relativeHeight="251658240" behindDoc="1" locked="0" layoutInCell="1" allowOverlap="1">
          <wp:simplePos x="0" y="0"/>
          <wp:positionH relativeFrom="page"><wp:align>center</wp:align></wp:positionH>
          <wp:positionV relativeFrom="page"><wp:align>center</wp:align></wp:positionV>
          <wp:extent cx="$wmCx" cy="$wmCy"/>
          <wp:effectExtent l="0" t="0" r="0" b="0"/>
          <wp:wrapNone/>
          <wp:docPr id="901" name="U3DiagonalWatermark"/>
          <a:graphic>
            <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">
              <pic:pic>
                <pic:nvPicPr><pic:cNvPr id="901" name="watermark.png"/><pic:cNvPicPr/></pic:nvPicPr>
                <pic:blipFill><a:blip r:embed="rIdWm1"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
                <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$wmCx" cy="$wmCy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>
              </pic:pic>
            </a:graphicData>
          </a:graphic>
        </wp:anchor>
      </w:drawing>
    </w:r>
  </w:p>''');
      } else {
        // VML fallback when running in headless test context without PDF rasterizer
        sb.write('''
  <w:p>
    <w:r>
      <w:pict>
        <v:shapetype id="_x0000_t136" coordsize="21600,21600" o:spt="136" adj="10800" path="m@7,l@8,m@5,21600l@6,21600e">
          <v:formulas><v:f eqn="sum #0 0 10800"/><v:f eqn="prod #0 2 1"/><v:f eqn="sum 21600 0 @1"/><v:f eqn="sum 0 0 @2"/><v:f eqn="sum 21600 0 @3"/><v:f eqn="if @0 @3 0"/><v:f eqn="if @0 21600 @1"/><v:f eqn="if @0 0 @2"/><v:f eqn="if @0 @4 21600"/><v:f eqn="mid @5 @6"/><v:f eqn="mid @8 @5"/><v:f eqn="mid @7 @8"/><v:f eqn="mid @6 @7"/><v:f eqn="sum @6 0 @5"/></v:formulas>
          <v:path textpathok="t" o:connecttype="custom" o:connectlocs="@9,0;@10,10800;@11,21600;@12,10800" o:connectangles="270,180,90,0"/>
          <v:textpath on="t" fitshape="t"/>
          <v:handles><v:h position="#0,bottomRight" xrange="6629,14971"/></v:handles>
        </v:shapetype>
        <v:shape id="PowerPlusWaterMarkObject1" o:spid="_x0000_s2049" type="#_x0000_t136" style="position:absolute;margin-left:0;margin-top:0;width:540pt;height:140pt;rotation:315;z-index:-251658240;mso-position-horizontal:center;mso-position-horizontal-relative:margin;mso-position-vertical:center;mso-position-vertical-relative:margin" fillcolor="#C8C8C8" stroked="f">
          <v:fill opacity=".30"/>
          <v:textpath style="font-family:&quot;$wmFont&quot;;font-size:68pt" string="$wm"/>
        </v:shape>
      </w:pict>
    </w:r>
  </w:p>''');
      }
    }

    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office">
  $sb
</w:hdr>''';
  }

  String _buildFooterXml({
    required ExportOptions options,
    required bool includeAutoPageNumber,
    bool hasFooterQr = false,
  }) {
    final fmt = options.formatting;
    final font = _esc(options.arabicFontFamily);

    String makeTextRun(String txt, {String color = '666666', int sz = 16}) =>
        '<w:r><w:rPr>'
        '<w:rFonts w:ascii="$font" w:hAnsi="$font" w:cs="$font"/>'
        '<w:color w:val="$color"/>'
        '<w:sz w:val="$sz"/><w:szCs w:val="$sz"/>'
        '</w:rPr>'
        '<w:t xml:space="preserve">${_esc(txt)}</w:t></w:r>';

    String buildSlotXml(HorizontalSlot slot) {
      final items = <String>[];
      if (fmt.footerAlignment == slot) {
        items.add(makeTextRun(ExportFormattingOptions.mandatoryFooterText));
      }
      if (includeAutoPageNumber && fmt.pageNumberAlignment == slot) {
        items.add('<w:fldSimple w:instr="PAGE"/>');
      }
      if (items.isEmpty) return '';
      return items.join(makeTextRun('  |  '));
    }

    final leftXml = buildSlotXml(HorizontalSlot.left);
    final centerTextXml = buildSlotXml(HorizontalSlot.center);
    final rightXml = buildSlotXml(HorizontalSlot.right);

    final (wMm, _) = fmt.resolvedPageSizeMm;
    final pageWTwips = (wMm * _mmToTwips).round();
    final marginTwips = (fmt.marginMm * _mmToTwips).round().clamp(280, 2400);
    final printableW = math.max(4000, pageWTwips - 2 * marginTwips);
    final sideW = fmt.hasCustomFooterWebsite
        ? (printableW * 0.27).round()
        : (printableW / 3).round();
    final centerW = printableW - (sideW * 2);

    final centerParagraphs = StringBuffer();
    if (hasFooterQr) {
      final qrSizeEmu = 10 * _emuPerMm; // Compact 10mm x 10mm scannable QR
      centerParagraphs.write('''
        <w:p><w:pPr><w:jc w:val="center"/><w:spacing w:before="0" w:after="20"/></w:pPr><w:r><w:drawing>
          <wp:inline distT="0" distB="0" distL="0" distR="0">
            <wp:extent cx="$qrSizeEmu" cy="$qrSizeEmu"/>
            <wp:effectExtent l="0" t="0" r="0" b="0"/>
            <wp:docPr id="905" name="FooterQrCode"/>
            <wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr>
            <a:graphic>
              <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">
                <pic:pic>
                  <pic:nvPicPr><pic:cNvPr id="905" name="footer_qr.png"/><pic:cNvPicPr/></pic:nvPicPr>
                  <pic:blipFill><a:blip r:embed="rIdFooterQr"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
                  <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$qrSizeEmu" cy="$qrSizeEmu"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>
                </pic:pic>
              </a:graphicData>
            </a:graphic>
          </wp:inline>
        </w:drawing></w:r></w:p>''');
    }
    if (fmt.hasCustomFooterWebsite) {
      centerParagraphs.write(
        '<w:p><w:pPr><w:jc w:val="center"/><w:spacing w:before="0" w:after="0"/></w:pPr>'
        '${makeTextRun(fmt.customFooterWebsite.trim(), color: '1D4ED8', sz: 14)}'
        '</w:p>',
      );
    }
    if (centerTextXml.isNotEmpty || centerParagraphs.isEmpty) {
      centerParagraphs.write(
        '<w:p><w:pPr><w:jc w:val="center"/><w:spacing w:before="0" w:after="0"/></w:pPr>$centerTextXml</w:p>',
      );
    }

    // Valid OOXML 3-column fixed-layout borderless table with tblGrid + trailing <w:p/>
    // so Microsoft Word Android & Desktop anchor the QR & website strictly at the bottom.
    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:ftr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">
  <w:tbl>
    <w:tblPr>
      <w:tblW w:w="$printableW" w:type="dxa"/>
      <w:tblLayout w:type="fixed"/>
      <w:tblBorders>
        <w:top w:val="single" w:sz="4" w:space="0" w:color="D0D7DE"/>
        <w:left w:val="none"/><w:bottom w:val="none"/>
        <w:right w:val="none"/><w:insideH w:val="none"/><w:insideV w:val="none"/>
      </w:tblBorders>
    </w:tblPr>
    <w:tblGrid>
      <w:gridCol w:w="$sideW"/>
      <w:gridCol w:w="$centerW"/>
      <w:gridCol w:w="$sideW"/>
    </w:tblGrid>
    <w:tr>
      <w:tc><w:tcPr><w:tcW w:w="$sideW" w:type="dxa"/><w:vAlign w:val="center"/></w:tcPr><w:p><w:pPr><w:jc w:val="left"/><w:spacing w:before="40" w:after="0"/></w:pPr>$leftXml</w:p></w:tc>
      <w:tc><w:tcPr><w:tcW w:w="$centerW" w:type="dxa"/><w:vAlign w:val="center"/></w:tcPr>$centerParagraphs</w:tc>
      <w:tc><w:tcPr><w:tcW w:w="$sideW" w:type="dxa"/><w:vAlign w:val="center"/></w:tcPr><w:p><w:pPr><w:jc w:val="right"/><w:spacing w:before="40" w:after="0"/></w:pPr>$rightXml</w:p></w:tc>
    </w:tr>
  </w:tbl>
  <w:p><w:pPr><w:spacing w:before="0" w:after="0"/><w:rPr><w:sz w:val="2"/></w:rPr></w:pPr></w:p>
</w:ftr>''';
  }

  String _buildDocumentXml({
    required List<PageLayout> pages,
    required ExportOptions options,
    required bool hasHeaderText,
    required bool hasWatermark,
    bool hasFooterQr = false,
    required Map<String, Uint8List> mediaFiles,
    required Map<String, String> mediaRelIds,
  }) {
    final body = StringBuffer();
    final fmt = options.formatting;
    final smartReflow = fmt.smartReflowLayout;
    final isExact = !smartReflow && options.mode == ExportLayoutMode.exactPosition;

    final (wMm, hMm) = fmt.resolvedPageSizeMm;
    final int pw = (wMm * _mmToTwips).round();
    final int ph = (hMm * _mmToTwips).round();
    final bool isLandscape = fmt.orientation == PageOrientationOption.landscape;

    int paragraphCounter = 0;
    int imageCounter = 0;

    for (var pi = 0; pi < pages.length; pi++) {
      final page = pages[pi];
      final effectiveBlocks =
          smartReflow ? _reflowBlocksForA4(page.blocks) : page.blocks;

      for (final block in effectiveBlocks) {
        // Handle visual blocks (figures/drawings/signatures/stamps)
        if (block.isVisualRegion) {
          if (!fmt.includeSourceImages) continue; // Exclude images
          final imgPath = block.croppedImagePath;
          if (imgPath != null && File(imgPath).existsSync()) {
            imageCounter++;
            final mediaPath = 'word/media/image_$imageCounter.png';
            final rId = 'rIdImg$imageCounter';
            mediaFiles[mediaPath] = File(imgPath).readAsBytesSync();
            mediaRelIds['media/image_$imageCounter.png'] = rId;

            final usableWmm = math.max(40.0, wMm - fmt.marginMm * 2);
            final targetWmm =
                (block.box.width * usableWmm).clamp(35.0, usableWmm);
            final targetHmm =
                (block.box.height * (hMm - fmt.marginMm * 2)).clamp(20.0, 140.0);
            final cx = (targetWmm * _emuPerMm).round();
            final cy = (targetHmm * _emuPerMm).round();
            body.write(
              _buildInlineImageParagraphXml(
                rId: rId,
                docPrId: imageCounter,
                cx: cx,
                cy: cy,
              ),
            );
          }
          continue;
        }

        if (block.type == BlockType.table && block.tableData != null) {
          body.write(_buildTableXml(block.tableData!, options));
          continue;
        }

        final isRtl = block.direction == 'rtl';
        final isHeading = block.type == BlockType.heading;
        final isCallout = block.type == BlockType.annotation;
        final isListItem = block.type == BlockType.listItem;
        final styleHeading = isHeading && fmt.styleHeadingsColorUnderline;

        final lineTexts = (smartReflow || !options.preserveLineBreaks)
            ? [_joinLinesCleanly(block.lines)]
            : block.lines.map((l) => l.text).toList();

        if (isListItem && lineTexts.isNotEmpty) {
          final marker = block.listInfo?.markerText ?? '•';
          if (!lineTexts[0].startsWith(marker)) {
            lineTexts[0] = '**$marker** ${lineTexts[0]}';
          }
        }

        final String jc;
        if (smartReflow &&
            block.type == BlockType.paragraph &&
            lineTexts.isNotEmpty &&
            lineTexts.first.length > 45) {
          jc = 'both';
        } else {
          jc = switch (block.alignment) {
            TextAlignment.center => 'center',
            TextAlignment.justify => 'both',
            TextAlignment.left => isRtl ? 'end' : 'start',
            TextAlignment.right => isRtl ? 'start' : 'end',
          };
        }

        final fontSizeHalfPt = switch (block.fontSizeClass) {
          FontSizeClass.title => 36,
          FontSizeClass.large => 30,
          FontSizeClass.small => 20,
          FontSizeClass.normal => isHeading ? 26 : 24,
        };

        final String? headingColor = !styleHeading
            ? null
            : fmt.headingColorHex;

        if (block.type == BlockType.paragraph &&
            lineTexts.isNotEmpty &&
            lineTexts.first.trim().isNotEmpty) {
          if (fmt.paragraphListStyle == ParagraphListStyle.numbered) {
            paragraphCounter++;
            lineTexts[0] = '$paragraphCounter. ${lineTexts[0]}';
          } else if (fmt.paragraphListStyle == ParagraphListStyle.bullets) {
            lineTexts[0] = '• ${lineTexts[0]}';
          }
        }

        if (isExact) {
          final x = (block.box.left * pw).round().clamp(0, pw);
          final y = (block.box.top * ph).round().clamp(0, ph);
          final w =
              ((block.box.right - block.box.left) * pw).round().clamp(720, pw);
          final h =
              ((block.box.bottom - block.box.top) * ph).round().clamp(240, ph);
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
              isBold: isHeading,
              isStrike: false,
              isUnderline: styleHeading,
              hexColor: styleHeading ? '0F4C5C' : null,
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
          if (isListItem) {
            body.write('<w:ind w:start="360"/>');
          }
          if (isCallout) {
            body.write(
              '<w:shd w:val="clear" w:color="auto" w:fill="EFF6FF"/>'
              '<w:pBdr><w:right w:val="single" w:sz="24" w:space="8" w:color="0EA5E9"/></w:pBdr>'
              '<w:ind w:start="240" w:end="240"/>',
            );
          } else if (styleHeading) {
            final borderSz = block.fontSizeClass == FontSizeClass.title ? 12 : 6;
            body.write(
              '<w:pBdr><w:bottom w:val="single" w:sz="$borderSz" w:space="4" w:color="${headingColor ?? '0EA5E9'}"/></w:pBdr>',
            );
          }
          body.write(
            '<w:spacing w:before="${((isHeading ? 12.0 : block.spaceBeforePt) * 20).round()}" w:after="${((isHeading ? 8.0 : block.spaceAfterPt) * 20).round()}"/>',
          );
          body.write('</w:pPr>');
          body.write(
            _buildRunsXml(
              lineTexts[li],
              block.direction,
              options,
              fontSizeHalfPt,
              isBold: isHeading,
              isStrike: hasStrike,
              isUnderline: styleHeading,
              hexColor: headingColor ?? (isCallout ? '0F4C5C' : null),
            ),
          );
          body.write('</w:p>');
        }
      }

      if (!smartReflow && pi < pages.length - 1) {
        body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
      }
    }

    final marginTwips = (fmt.marginMm * _mmToTwips).round().clamp(280, 2400);
    // Keep w:footer snug near the bottom paper edge (~5mm) and keep w:bottom
    // gentle so the original page layout & page breaks are NEVER disrupted.
    final footerTwips = hasFooterQr
        ? 280 // ~5mm from bottom edge
        : (fmt.footerHeightMm * _mmToTwips).round().clamp(280, 680);
    final bottomTwips = hasFooterQr
        ? math.max(marginTwips, footerTwips + 740) // ~18mm total bottom clearance
        : fmt.hasCustomFooterWebsite
            ? math.max(marginTwips, footerTwips + 440)
            : math.max(marginTwips, footerTwips + 340);
    final headerTwips = hasHeaderText ? math.min(marginTwips, 460) : 340;

    final marginXml = isExact
        ? '<w:pgMar w:top="0" w:right="0" w:bottom="$bottomTwips" w:left="0" w:header="$headerTwips" w:footer="$footerTwips"/>'
        : '<w:pgMar w:top="$marginTwips" w:right="$marginTwips" w:bottom="$bottomTwips" w:left="$marginTwips" w:header="$headerTwips" w:footer="$footerTwips"/>';

    final pgSzXml = isLandscape
        ? '<w:pgSz w:w="$pw" w:h="$ph" w:orient="landscape"/>'
        : '<w:pgSz w:w="$pw" w:h="$ph"/>';

    final pageBorderXml = fmt.addPageBorder
        ? '<w:pgBorders w:offsetFrom="page">'
            '<w:top w:val="single" w:sz="12" w:space="24" w:color="${fmt.pageBorderColorHex}"/>'
            '<w:left w:val="single" w:sz="12" w:space="24" w:color="${fmt.pageBorderColorHex}"/>'
            '<w:bottom w:val="single" w:sz="12" w:space="24" w:color="${fmt.pageBorderColorHex}"/>'
            '<w:right w:val="single" w:sz="12" w:space="24" w:color="${fmt.pageBorderColorHex}"/>'
            '</w:pgBorders>'
        : '';

    final headerFooterRefs = StringBuffer();
    if (hasHeaderText && fmt.headerMode == PageHeaderMode.firstPageOnly) {
      headerFooterRefs
          .write('<w:headerReference w:type="first" r:id="rIdHeader1"/>');
      if (hasWatermark) {
        headerFooterRefs
            .write('<w:headerReference w:type="default" r:id="rIdHeader1"/>');
      }
      headerFooterRefs
          .write('<w:footerReference w:type="first" r:id="rIdFooter1"/>');
      headerFooterRefs
          .write('<w:footerReference w:type="default" r:id="rIdFooter1"/>');
      headerFooterRefs.write('<w:titlePg/>');
    } else {
      if (hasHeaderText || hasWatermark) {
        headerFooterRefs
            .write('<w:headerReference w:type="default" r:id="rIdHeader1"/>');
      }
      headerFooterRefs
          .write('<w:footerReference w:type="default" r:id="rIdFooter1"/>');
    }

    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">
  <w:body>$body<w:sectPr>$headerFooterRefs$pgSzXml$marginXml$pageBorderXml<w:bidi/></w:sectPr></w:body>
</w:document>''';
  }

  String _buildInlineImageParagraphXml({
    required String rId,
    required int docPrId,
    required int cx,
    required int cy,
  }) {
    return '''<w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:r><w:drawing>
      <wp:inline distT="0" distB="0" distL="0" distR="0">
        <wp:extent cx="$cx" cy="$cy"/>
        <wp:docPr id="$docPrId" name="Image $docPrId"/>
        <a:graphic>
          <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">
            <pic:pic>
              <pic:nvPicPr><pic:cNvPr id="$docPrId" name="Image $docPrId"/><pic:cNvPicPr/></pic:nvPicPr>
              <pic:blipFill><a:blip r:embed="$rId"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
              <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>
            </pic:pic>
          </a:graphicData>
        </a:graphic>
      </wp:inline>
    </w:drawing></w:r></w:p>''';
  }

  String _buildRunsXml(
    String text,
    String defaultDirection,
    ExportOptions options,
    int sizeHalfPt, {
    required bool isBold,
    required bool isStrike,
    bool isUnderline = false,
    String? hexColor,
  }) {
    final inlineSpans = RichMarkdownParser.parseInlineSpans(text);
    final font = _esc(options.arabicFontFamily);
    final sb = StringBuffer();
    for (final span in inlineSpans) {
      final runs = BidiUtils.splitByScript(
        span.text,
        defaultDirection: defaultDirection,
        arabicLocale: options.arabicLocale,
      );
      final runBold = isBold || span.isBold;
      final runStrike = isStrike || span.isStrike;
      final runColor =
          hexColor ?? (span.isBold && !isBold ? '0F4C5C' : null);

      for (final r in runs) {
        sb.write('<w:r><w:rPr>');
        sb.write('<w:rFonts w:ascii="$font" w:hAnsi="$font" w:cs="$font"/>');
        sb.write('<w:sz w:val="$sizeHalfPt"/><w:szCs w:val="$sizeHalfPt"/>');
        if (runBold) sb.write('<w:b/><w:bCs/>');
        if (isUnderline) sb.write('<w:u w:val="single"/>');
        if (runColor != null) sb.write('<w:color w:val="$runColor"/>');
        if (runStrike) sb.write('<w:strike/>');
        if (r.isRtl) sb.write('<w:rtl/>');
        sb.write('<w:lang w:val="en-US" w:bidi="${options.arabicLocale}"/>');
        sb.write('</w:rPr><w:t xml:space="preserve">${_esc(r.text)}</w:t></w:r>');
      }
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
    for (var rIdx = 0; rIdx < grid.length; rIdx++) {
      final row = grid[rIdx];
      final isHeaderRow = rIdx == 0;
      final cellFill = isHeaderRow
          ? 'E6F2F5'
          : (rIdx.isOdd ? 'FFFFFF' : 'F8FAFC');
      sb.write('<w:tr>');
      for (final cellText in row) {
        sb.write(
          '<w:tc><w:tcPr><w:shd w:val="clear" w:color="auto" w:fill="$cellFill"/></w:tcPr><w:p><w:pPr>',
        );
        if (isRtl) sb.write('<w:bidi/>');
        sb.write('</w:pPr>');
        sb.write(
          _buildRunsXml(
            cellText,
            table.columnDirection,
            options,
            22,
            isBold: isHeaderRow,
            isStrike: false,
            hexColor: isHeaderRow ? '0F4C5C' : null,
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

  String _buildContentTypesXml({
    required bool hasHeader,
    required bool hasPngMedia,
  }) {
    final extra = StringBuffer();
    if (hasPngMedia) {
      extra.write('<Default Extension="png" ContentType="image/png"/>');
    }
    if (hasHeader) {
      extra.write(
        '<Override PartName="/word/header1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/>',
      );
    }
    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  $extra
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/>
  <Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
</Types>''';
  }

  String _buildDocumentRelsXml({
    required bool hasHeader,
    required Map<String, String> mediaRelIds,
  }) {
    final sb = StringBuffer();
    sb.write(
      '<Relationship Id="rIdFooter1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/>',
    );
    sb.write(
      '<Relationship Id="rIdSettings1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/>',
    );
    sb.write(
      '<Relationship Id="rIdStyles1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>',
    );
    if (hasHeader) {
      sb.write(
        '<Relationship Id="rIdHeader1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header1.xml"/>',
      );
    }
    for (final entry in mediaRelIds.entries) {
      sb.write(
        '<Relationship Id="${entry.value}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="${entry.key}"/>',
      );
    }
    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  $sb
</Relationships>''';
  }

  static const _rootRelsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>''';

  String _buildHeaderRelsXml(Map<String, String> rels) {
    final sb = StringBuffer();
    rels.forEach((id, target) {
      sb.write(
        '<Relationship Id="$id" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="$target"/>',
      );
    });
    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  $sb
</Relationships>''';
  }

  // Modern OOXML settings (Word 2013+/Mobile) with ZERO read-only / protection flags
  static const _settingsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:zoom w:percent="100"/>
  <w:compat>
    <w:compatSetting w:name="compatibilityMode" w:uri="http://schemas.microsoft.com/office/word" w:val="15"/>
  </w:compat>
</w:settings>''';

  static const _stylesXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:style w:type="paragraph" w:default="1" w:styleId="Normal">
    <w:name w:val="Normal"/>
    <w:pPr><w:bidi/></w:pPr>
    <w:rPr><w:sz w:val="24"/><w:szCs w:val="24"/></w:rPr>
  </w:style>
</w:styles>''';
}

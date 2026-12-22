enum ExportLayoutMode { flow, exactPosition }

enum ExportFormat { docx, pdf, searchablePdf, image, txt, markdown }

enum ParagraphListStyle { none, numbered, bullets }

enum PaperSizeOption { a4, a5, letter, legal }

enum PageOrientationOption { portrait, landscape }

enum PageHeaderMode { none, firstPageOnly, allPages }

enum HorizontalSlot { left, center, right }

enum CustomLogoPlacement { none, topRight, topCenter, topLeft, watermark }

extension PaperSizeDimensions on PaperSizeOption {
  /// Returns `(widthMm, heightMm)` in portrait orientation.
  (double, double) get portraitMm => switch (this) {
        PaperSizeOption.a4 => (210.0, 297.0),
        PaperSizeOption.a5 => (148.0, 210.0),
        PaperSizeOption.letter => (215.9, 279.4),
        PaperSizeOption.legal => (215.9, 355.6),
      };

  String get label => switch (this) {
        PaperSizeOption.a4 => 'A4',
        PaperSizeOption.a5 => 'A5',
        PaperSizeOption.letter => 'Letter',
        PaperSizeOption.legal => 'Legal',
      };
}

class ExportFormattingOptions {
  const ExportFormattingOptions({
    this.smartReflowLayout = true,
    this.paperSize = PaperSizeOption.a4,
    this.orientation = PageOrientationOption.portrait,
    this.marginMm = 16.0,
    this.footerHeightMm = 10.0,
    this.headerMode = PageHeaderMode.none,
    this.headerText = '',
    this.includeSourceImages = true,
    this.arabicFontFamily = 'Arial',
    this.styleHeadingsColorUnderline = true,
    this.headingColorHex = '0F4C5C',
    this.pageBorderColorHex = '0F4C5C',
    this.watermarkText = '',
    this.customLogoPath = '',
    this.customLogoPlacement = CustomLogoPlacement.none,
    this.footerAlignment = HorizontalSlot.left,
    this.pageNumberAlignment = HorizontalSlot.center,
    this.dateTimeAlignment = HorizontalSlot.right,
    this.autoNumberPages = false,
    this.paragraphListStyle = ParagraphListStyle.none,
    this.addPageBorder = false,
    this.includeDateTimeFooter = false,
    this.customFooterWebsite = '',
    this.includeFooterQrCode = false,
  });

  static const List<String> supportedArabicFonts = [
    'Arial',
    'Times New Roman',
    'Traditional Arabic',
    'Sakkal Majalla',
    'Cairo',
    'Amiri',
  ];

  static const List<String> headingColorPalette = [
    '0F4C5C', // Deep Teal
    '1D4ED8', // Royal Blue
    'B91C1C', // Crimson Red
    '047857', // Emerald Green
    '6D28D9', // Royal Purple
    '92400E', // Warm Bronze
    '1F2937', // Charcoal
  ];

  final bool smartReflowLayout;
  final PaperSizeOption paperSize;
  final PageOrientationOption orientation;
  final double marginMm;
  final double footerHeightMm;
  final PageHeaderMode headerMode;
  final String headerText;
  final bool includeSourceImages;
  final String arabicFontFamily;
  final bool styleHeadingsColorUnderline;
  final String headingColorHex;
  final String pageBorderColorHex;
  final String watermarkText;
  final String customLogoPath;
  final CustomLogoPlacement customLogoPlacement;
  final HorizontalSlot footerAlignment;
  final HorizontalSlot pageNumberAlignment;
  final HorizontalSlot dateTimeAlignment;
  final bool autoNumberPages;
  final ParagraphListStyle paragraphListStyle;
  final bool addPageBorder;
  final bool includeDateTimeFooter;
  final String customFooterWebsite;
  final bool includeFooterQrCode;

  bool get hasCustomFooterWebsite => customFooterWebsite.trim().isNotEmpty;
  bool get hasFooterQrCode => includeFooterQrCode && hasCustomFooterWebsite;

  /// Automatically expands footer height when a website URL or QR code is enabled.
  double get effectiveFooterHeightMm {
    if (hasFooterQrCode) {
      return footerHeightMm < 24.0 ? 24.0 : footerHeightMm;
    }
    if (hasCustomFooterWebsite) {
      return footerHeightMm < 14.0 ? 14.0 : footerHeightMm;
    }
    return footerHeightMm;
  }

  /// Automatically expands bottom margin so page body never overlaps the QR footer.
  double get effectiveBottomMarginMm {
    if (hasFooterQrCode) {
      return marginMm < 28.0 ? 28.0 : marginMm;
    }
    if (hasCustomFooterWebsite) {
      return marginMm < 18.0 ? 18.0 : marginMm;
    }
    return marginMm;
  }

  /// Mandatory footer text required on EVERY exported page (cannot be disabled).
  static const String mandatoryFooterText = 'U3 Degitizer';

  (double, double) get resolvedPageSizeMm {
    final (w, h) = paperSize.portraitMm;
    return orientation == PageOrientationOption.landscape ? (h, w) : (w, h);
  }

  ExportFormattingOptions copyWith({
    bool? smartReflowLayout,
    PaperSizeOption? paperSize,
    PageOrientationOption? orientation,
    double? marginMm,
    double? footerHeightMm,
    PageHeaderMode? headerMode,
    String? headerText,
    bool? includeSourceImages,
    String? arabicFontFamily,
    bool? styleHeadingsColorUnderline,
    String? headingColorHex,
    String? pageBorderColorHex,
    String? watermarkText,
    String? customLogoPath,
    CustomLogoPlacement? customLogoPlacement,
    HorizontalSlot? footerAlignment,
    HorizontalSlot? pageNumberAlignment,
    HorizontalSlot? dateTimeAlignment,
    bool? autoNumberPages,
    ParagraphListStyle? paragraphListStyle,
    bool? addPageBorder,
    bool? includeDateTimeFooter,
    String? customFooterWebsite,
    bool? includeFooterQrCode,
  }) {
    return ExportFormattingOptions(
      smartReflowLayout: smartReflowLayout ?? this.smartReflowLayout,
      paperSize: paperSize ?? this.paperSize,
      orientation: orientation ?? this.orientation,
      marginMm: marginMm ?? this.marginMm,
      footerHeightMm: footerHeightMm ?? this.footerHeightMm,
      headerMode: headerMode ?? this.headerMode,
      headerText: headerText ?? this.headerText,
      includeSourceImages: includeSourceImages ?? this.includeSourceImages,
      arabicFontFamily: arabicFontFamily ?? this.arabicFontFamily,
      styleHeadingsColorUnderline:
          styleHeadingsColorUnderline ?? this.styleHeadingsColorUnderline,
      headingColorHex: headingColorHex ?? this.headingColorHex,
      pageBorderColorHex: pageBorderColorHex ?? this.pageBorderColorHex,
      watermarkText: watermarkText ?? this.watermarkText,
      customLogoPath: customLogoPath ?? this.customLogoPath,
      customLogoPlacement: customLogoPlacement ?? this.customLogoPlacement,
      footerAlignment: footerAlignment ?? this.footerAlignment,
      pageNumberAlignment: pageNumberAlignment ?? this.pageNumberAlignment,
      dateTimeAlignment: dateTimeAlignment ?? this.dateTimeAlignment,
      autoNumberPages: autoNumberPages ?? this.autoNumberPages,
      paragraphListStyle: paragraphListStyle ?? this.paragraphListStyle,
      addPageBorder: addPageBorder ?? this.addPageBorder,
      includeDateTimeFooter:
          includeDateTimeFooter ?? this.includeDateTimeFooter,
      customFooterWebsite: customFooterWebsite ?? this.customFooterWebsite,
      includeFooterQrCode: includeFooterQrCode ?? this.includeFooterQrCode,
    );
  }

  Map<String, dynamic> toJson() => {
        'smartReflowLayout': smartReflowLayout,
        'paperSize': paperSize.name,
        'orientation': orientation.name,
        'marginMm': marginMm,
        'footerHeightMm': footerHeightMm,
        'headerMode': headerMode.name,
        'headerText': headerText,
        'includeSourceImages': includeSourceImages,
        'arabicFontFamily': arabicFontFamily,
        'styleHeadingsColorUnderline': styleHeadingsColorUnderline,
        'headingColorHex': headingColorHex,
        'pageBorderColorHex': pageBorderColorHex,
        'watermarkText': watermarkText,
        'customLogoPath': customLogoPath,
        'customLogoPlacement': customLogoPlacement.name,
        'footerAlignment': footerAlignment.name,
        'pageNumberAlignment': pageNumberAlignment.name,
        'dateTimeAlignment': dateTimeAlignment.name,
        'autoNumberPages': autoNumberPages,
        'paragraphListStyle': paragraphListStyle.name,
        'addPageBorder': addPageBorder,
        'includeDateTimeFooter': includeDateTimeFooter,
        'customFooterWebsite': customFooterWebsite,
        'includeFooterQrCode': includeFooterQrCode,
        'mandatoryFooterText': mandatoryFooterText,
      };

  factory ExportFormattingOptions.fromJson(Map<String, dynamic> json) {
    return ExportFormattingOptions(
      smartReflowLayout: json['smartReflowLayout'] != false,
      paperSize: PaperSizeOption.values.firstWhere(
        (e) => e.name == json['paperSize'],
        orElse: () => PaperSizeOption.a4,
      ),
      orientation: PageOrientationOption.values.firstWhere(
        (e) => e.name == json['orientation'],
        orElse: () => PageOrientationOption.portrait,
      ),
      marginMm: (json['marginMm'] as num?)?.toDouble() ?? 16.0,
      footerHeightMm: (json['footerHeightMm'] as num?)?.toDouble() ?? 10.0,
      headerMode: PageHeaderMode.values.firstWhere(
        (e) => e.name == json['headerMode'],
        orElse: () => PageHeaderMode.none,
      ),
      headerText: (json['headerText'] as String?) ?? '',
      includeSourceImages: json['includeSourceImages'] != false,
      arabicFontFamily: (json['arabicFontFamily'] as String?) ?? 'Arial',
      styleHeadingsColorUnderline: json['styleHeadingsColorUnderline'] != false,
      headingColorHex: (json['headingColorHex'] as String?) ?? '0F4C5C',
      pageBorderColorHex: (json['pageBorderColorHex'] as String?) ?? '0F4C5C',
      watermarkText: (json['watermarkText'] as String?) ?? '',
      customLogoPath: (json['customLogoPath'] as String?) ?? '',
      customLogoPlacement: CustomLogoPlacement.values.firstWhere(
        (e) => e.name == json['customLogoPlacement'],
        orElse: () => CustomLogoPlacement.none,
      ),
      footerAlignment: HorizontalSlot.values.firstWhere(
        (e) => e.name == json['footerAlignment'],
        orElse: () => HorizontalSlot.left,
      ),
      pageNumberAlignment: HorizontalSlot.values.firstWhere(
        (e) => e.name == json['pageNumberAlignment'],
        orElse: () => HorizontalSlot.center,
      ),
      dateTimeAlignment: HorizontalSlot.values.firstWhere(
        (e) => e.name == json['dateTimeAlignment'],
        orElse: () => HorizontalSlot.right,
      ),
      autoNumberPages: json['autoNumberPages'] == true,
      paragraphListStyle: ParagraphListStyle.values.firstWhere(
        (e) => e.name == json['paragraphListStyle'],
        orElse: () => ParagraphListStyle.none,
      ),
      addPageBorder: json['addPageBorder'] == true,
      includeDateTimeFooter: json['includeDateTimeFooter'] == true,
      customFooterWebsite: (json['customFooterWebsite'] as String?) ?? '',
      includeFooterQrCode: json['includeFooterQrCode'] == true,
    );
  }
}

class ExportOptions {
  const ExportOptions({
    this.mode = ExportLayoutMode.flow,
    this.format = ExportFormat.docx,
    this.preserveLineBreaks = true,
    this.arabicFontFamily = 'Arial',
    this.arabicLocale = 'ar-EG',
    this.embedImages = true,
    this.formatting = const ExportFormattingOptions(),
  });

  final ExportLayoutMode mode;
  final ExportFormat format;
  final bool preserveLineBreaks;
  final String arabicFontFamily;
  final String arabicLocale; // 'ar-EG' | 'ar-SA'
  final bool embedImages;
  final ExportFormattingOptions formatting;
}

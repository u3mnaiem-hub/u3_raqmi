enum ExportLayoutMode { flow, exactPosition }

enum ExportFormat { docx, pdf, image }

enum ParagraphListStyle { none, numbered, bullets }

enum PaperSizeOption { a4, a5, letter, legal }

enum PageOrientationOption { portrait, landscape }

enum PageHeaderMode { none, firstPageOnly, allPages }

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
    this.styleHeadingsColorUnderline = false,
    this.autoNumberPages = false,
    this.paragraphListStyle = ParagraphListStyle.none,
    this.addPageBorder = false,
    this.includeDateTimeFooter = false,
  });

  /// true = Smart app reflow filling full page width naturally.
  /// false = Strict original page layout & original line breaks.
  final bool smartReflowLayout;

  /// Paper size (A4 by default).
  final PaperSizeOption paperSize;

  /// Portrait (default) or Landscape.
  final PageOrientationOption orientation;

  /// Page margins in millimeters (5..40 mm).
  final double marginMm;

  /// Footer height / distance from page bottom in millimeters (5..30 mm).
  final double footerHeightMm;

  /// Header placement: none, first page only, or all pages.
  final PageHeaderMode headerMode;

  /// Text rendered in the header when [headerMode] != none.
  final String headerText;

  /// true = crop & transfer figures/drawings/signatures/stamps from source image.
  /// false = exclude all images and export text only.
  final bool includeSourceImages;

  /// Write headings in a distinct accent color (#0F4C5C) and underlined.
  final bool styleHeadingsColorUnderline;

  /// Automatically number pages if no page_number block is already present.
  final bool autoNumberPages;

  /// Optional numbering or bullets for body paragraphs.
  final ParagraphListStyle paragraphListStyle;

  /// Add a clean border frame around each exported page.
  final bool addPageBorder;

  /// Optional date & time in the footer alongside the mandatory app footer.
  final bool includeDateTimeFooter;

  /// Mandatory footer text required on EVERY exported page (cannot be disabled).
  static const String mandatoryFooterText = 'U3M degitizer app';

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
    bool? styleHeadingsColorUnderline,
    bool? autoNumberPages,
    ParagraphListStyle? paragraphListStyle,
    bool? addPageBorder,
    bool? includeDateTimeFooter,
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
      styleHeadingsColorUnderline:
          styleHeadingsColorUnderline ?? this.styleHeadingsColorUnderline,
      autoNumberPages: autoNumberPages ?? this.autoNumberPages,
      paragraphListStyle: paragraphListStyle ?? this.paragraphListStyle,
      addPageBorder: addPageBorder ?? this.addPageBorder,
      includeDateTimeFooter:
          includeDateTimeFooter ?? this.includeDateTimeFooter,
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
        'styleHeadingsColorUnderline': styleHeadingsColorUnderline,
        'autoNumberPages': autoNumberPages,
        'paragraphListStyle': paragraphListStyle.name,
        'addPageBorder': addPageBorder,
        'includeDateTimeFooter': includeDateTimeFooter,
        'mandatoryFooterText': mandatoryFooterText,
      };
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

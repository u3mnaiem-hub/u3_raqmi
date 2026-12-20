enum ExportLayoutMode { flow, exactPosition }

enum ExportFormat { docx, pdf, image }

enum ParagraphListStyle { none, numbered, bullets }

class ExportFormattingOptions {
  const ExportFormattingOptions({
    this.smartReflowLayout = true,
    this.styleHeadingsColorUnderline = false,
    this.autoNumberPages = false,
    this.paragraphListStyle = ParagraphListStyle.none,
    this.addPageBorder = false,
    this.includeDateTimeFooter = false,
  });

  /// true = Smart app A4 reflow (fills full A4 page width naturally without
  /// narrow source-paper line wraps).
  /// false = Strict original page layout & original line breaks.
  final bool smartReflowLayout;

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

  ExportFormattingOptions copyWith({
    bool? smartReflowLayout,
    bool? styleHeadingsColorUnderline,
    bool? autoNumberPages,
    ParagraphListStyle? paragraphListStyle,
    bool? addPageBorder,
    bool? includeDateTimeFooter,
  }) {
    return ExportFormattingOptions(
      smartReflowLayout: smartReflowLayout ?? this.smartReflowLayout,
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

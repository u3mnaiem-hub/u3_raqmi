enum ExportLayoutMode { flow, exactPosition }

enum ExportFormat { docx, xlsx, pdf, searchablePdf, image, txt, markdown }

enum ParagraphListStyle { none, numbered, bullets }

enum PaperSizeOption { a4, a5, letter, legal }

enum PageOrientationOption { portrait, landscape }

enum PageHeaderMode { none, firstPageOnly, allPages }

enum HorizontalSlot { left, center, right }

enum CustomLogoPlacement { none, topRight, topCenter, topLeft, watermark }

/// Built-in visual export templates applied to PDF & DOCX outputs.
enum DocumentTemplate {
  smartReport,
  geminiBanner,
  classicFormal,
  academicNotes,
  compactPrint,
  originalFast,
}

extension DocumentTemplateDetails on DocumentTemplate {
  String label({required bool isAr}) => switch (this) {
        DocumentTemplate.smartReport =>
          isAr ? 'تقرير ذكي (الحالي)' : 'Smart Report',
        DocumentTemplate.geminiBanner =>
          isAr ? 'تصميم Gemini (شريط علوي)' : 'Gemini Banner',
        DocumentTemplate.classicFormal =>
          isAr ? 'كلاسيكي رسمي' : 'Classic Formal',
        DocumentTemplate.academicNotes =>
          isAr ? 'أكاديمي / مذكرات' : 'Academic Notes',
        DocumentTemplate.compactPrint =>
          isAr ? 'عصري مدمج' : 'Compact Print',
        DocumentTemplate.originalFast =>
          isAr ? 'مطابق للأصل (سريع)' : 'Original (Fast)',
      };

  String shortDescription({required bool isAr}) => switch (this) {
        DocumentTemplate.smartReport => isAr
            ? 'عناوين ملونة وتحتها خط + شريط أزرق للملاحظات'
            : 'Colored underlined headings + blue callout bar',
        DocumentTemplate.geminiBanner => isAr
            ? 'شريط أزرق علوي للعنوان الرئيسي + بطاقات أنيقة'
            : 'Blue top banner for main title + styled cards',
        DocumentTemplate.classicFormal => isAr
            ? 'أبيض وأسود رسمي بدون أشرطة أو ألوان + إطار'
            : 'Formal B&W with subtle page border',
        DocumentTemplate.academicNotes => isAr
            ? 'تباعد مريح للقراءة + صناديق مميزة للملاحظات'
            : 'Comfortable spacing + highlighted note boxes',
        DocumentTemplate.compactPrint => isAr
            ? 'خط أصغر وهوامش أضيق لتقليل عدد الصفحات'
            : 'Tighter margins & smaller text for printing',
        DocumentTemplate.originalFast => isAr
            ? 'يحافظ على الترتيب الأصلي بأقصى سرعة تحويل'
            : 'Original line order with fastest export speed',
      };

  bool get useTitleBanner => this == DocumentTemplate.geminiBanner;

  bool get showCalloutBox =>
      this != DocumentTemplate.classicFormal &&
      this != DocumentTemplate.originalFast;

  String get bannerBgHex => switch (this) {
        DocumentTemplate.geminiBanner => '0F4C5C',
        _ => '0F4C5C',
      };

  String get calloutBgHex => switch (this) {
        DocumentTemplate.academicNotes => 'ECFDF5',
        DocumentTemplate.geminiBanner => 'EFF6FF',
        DocumentTemplate.compactPrint => 'F8FAFC',
        _ => 'EFF6FF',
      };

  String get calloutBarHex => switch (this) {
        DocumentTemplate.academicNotes => '059669',
        DocumentTemplate.geminiBanner => '1D4ED8',
        DocumentTemplate.compactPrint => '64748B',
        _ => '0EA5E9',
      };

  String get defaultHeadingColorHex => switch (this) {
        DocumentTemplate.geminiBanner => '1D4ED8',
        DocumentTemplate.classicFormal => '1F2937',
        DocumentTemplate.academicNotes => '047857',
        DocumentTemplate.compactPrint => '1F2937',
        DocumentTemplate.originalFast => '1F2937',
        DocumentTemplate.smartReport => '0F4C5C',
      };

  String get tableHeaderBgHex => switch (this) {
        DocumentTemplate.geminiBanner => 'DBEAFE',
        DocumentTemplate.classicFormal => 'F1F5F9',
        DocumentTemplate.academicNotes => 'D1FAE5',
        DocumentTemplate.compactPrint => 'F1F5F9',
        DocumentTemplate.originalFast => 'F8FAFC',
        DocumentTemplate.smartReport => 'E6F2F5',
      };
}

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
    this.template = DocumentTemplate.smartReport,
    this.bodyFontSizePt = 11.0,
    this.lineSpacing = 1.0,
    this.titleAlignment = HorizontalSlot.center,
    this.paperSize = PaperSizeOption.a4,
    this.orientation = PageOrientationOption.portrait,
    this.marginMm = 16.0,
    this.footerHeightMm = 10.0,
    this.headerMode = PageHeaderMode.none,
    this.headerText = '',
    this.headerRightText = '',
    this.headerLeftText = '',
    this.includeSourceImages = true,
    this.arabicFontFamily = 'Arial',
    this.styleHeadingsColorUnderline = true,
    this.headingColorHex = '0F4C5C',
    this.pageBorderColorHex = '0F4C5C',
    this.watermarkText = '',
    this.customLogoPath = '',
    this.customLogoPlacement = CustomLogoPlacement.none,
    this.headerLogoSizeMm = 16.0,
    this.allowHeaderLogoOverflow = true,
    this.footerAlignment = HorizontalSlot.left,
    this.pageNumberAlignment = HorizontalSlot.center,
    this.dateTimeAlignment = HorizontalSlot.left,
    this.autoNumberPages = false,
    this.paragraphListStyle = ParagraphListStyle.none,
    this.addPageBorder = false,
    this.includeDateTimeFooter = false,
    this.customFooterWebsite = '',
    this.footerWebsiteAlignment = HorizontalSlot.center,
    this.footerRightText = '',
    this.footerCenterText = '',
    this.footerLeftText = '',
    this.includeFooterQrCode = false,
    this.footerQrImagePath = '',
    this.footerQrAlignment = HorizontalSlot.right,
    this.footerQrSizeMm = 14.0,
    this.allowFooterQrOverflow = true,
    this.includeCoverPage = false,
    this.coverImagePath = '',
    this.coverImageFullPage = true,
    this.coverTitle = '',
    this.coverSubtitle = '',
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
  final DocumentTemplate template;
  final double bodyFontSizePt;
  final double lineSpacing;
  final HorizontalSlot titleAlignment;
  final PaperSizeOption paperSize;
  final PageOrientationOption orientation;
  final double marginMm;
  final double footerHeightMm;
  final PageHeaderMode headerMode;
  final String headerText; // Center header text (kept as headerText for compatibility)
  final String headerRightText;
  final String headerLeftText;
  final bool includeSourceImages;
  final String arabicFontFamily;
  final bool styleHeadingsColorUnderline;
  final String headingColorHex;
  final String pageBorderColorHex;
  final String watermarkText;
  final String customLogoPath;
  final CustomLogoPlacement customLogoPlacement;
  final double headerLogoSizeMm;
  final bool allowHeaderLogoOverflow;
  final HorizontalSlot footerAlignment;
  final HorizontalSlot pageNumberAlignment;
  final HorizontalSlot dateTimeAlignment;
  final bool autoNumberPages;
  final ParagraphListStyle paragraphListStyle;
  final bool addPageBorder;
  final bool includeDateTimeFooter;
  final String customFooterWebsite;
  final HorizontalSlot footerWebsiteAlignment;
  final String footerRightText;
  final String footerCenterText;
  final String footerLeftText;
  final bool includeFooterQrCode;
  final String footerQrImagePath;
  final HorizontalSlot footerQrAlignment;
  final double footerQrSizeMm;
  final bool allowFooterQrOverflow;
  final bool includeCoverPage;
  final String coverImagePath;
  final bool coverImageFullPage;
  final String coverTitle;
  final String coverSubtitle;

  bool get hasAnyHeaderText =>
      headerMode != PageHeaderMode.none &&
      (headerText.trim().isNotEmpty ||
          headerRightText.trim().isNotEmpty ||
          headerLeftText.trim().isNotEmpty);

  bool get hasHeaderLogo =>
      customLogoPath.trim().isNotEmpty &&
      (customLogoPlacement == CustomLogoPlacement.topRight ||
          customLogoPlacement == CustomLogoPlacement.topCenter ||
          customLogoPlacement == CustomLogoPlacement.topLeft);

  /// Downward overflow past the header area is allowed ONLY when the logo is centered.
  bool get isHeaderLogoOverflowActive =>
      hasHeaderLogo &&
      customLogoPlacement == CustomLogoPlacement.topCenter &&
      allowHeaderLogoOverflow &&
      headerLogoSizeMm > 16.0;

  bool get hasCustomFooterWebsite => customFooterWebsite.trim().isNotEmpty;
  bool get hasFooterQrImage => footerQrImagePath.trim().isNotEmpty;
  bool get hasFooterQrCode =>
      (includeFooterQrCode && hasCustomFooterWebsite) || hasFooterQrImage;

  bool get isFooterQrOverflowActive =>
      hasFooterQrCode && allowFooterQrOverflow && footerQrSizeMm > 12.0;

  bool get hasAnyCustomFooterText =>
      footerRightText.trim().isNotEmpty ||
      footerCenterText.trim().isNotEmpty ||
      footerLeftText.trim().isNotEmpty;

  bool get hasCoverContent =>
      includeCoverPage &&
      (coverImagePath.trim().isNotEmpty ||
          coverTitle.trim().isNotEmpty ||
          coverSubtitle.trim().isNotEmpty);

  /// Gentle footer height — never bloats the page or breaks layout.
  double get effectiveFooterHeightMm {
    if (hasFooterQrCode && !isFooterQrOverflowActive) {
      return footerHeightMm < 15.0 ? 15.0 : footerHeightMm;
    }
    if (hasCustomFooterWebsite || hasAnyCustomFooterText) {
      return footerHeightMm < 12.0 ? 12.0 : footerHeightMm;
    }
    return footerHeightMm;
  }

  /// Preserves page margins closely so original layout stays intact.
  double get effectiveBottomMarginMm {
    if (hasFooterQrCode && !isFooterQrOverflowActive) {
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

  String headerTextForSlot(HorizontalSlot slot) => switch (slot) {
        HorizontalSlot.right => headerRightText.trim(),
        HorizontalSlot.center => headerText.trim(),
        HorizontalSlot.left => headerLeftText.trim(),
      };

  String footerTextForSlot(HorizontalSlot slot) => switch (slot) {
        HorizontalSlot.right => footerRightText.trim(),
        HorizontalSlot.center => footerCenterText.trim(),
        HorizontalSlot.left => footerLeftText.trim(),
      };

  /// Analyzes all Header & Footer slots, Logo/QR overflow rules, and Cover Page
  /// readiness so the user gets a clear reminder of what is available vs
  /// unavailable when configuring or saving a favorite formatting preset.
  FormattingAvailabilityReport buildAvailabilityReport({required bool isAr}) {
    final headerSlots = <HorizontalSlot, List<String>>{
      HorizontalSlot.right: [],
      HorizontalSlot.center: [],
      HorizontalSlot.left: [],
    };
    final footerSlots = <HorizontalSlot, List<String>>{
      HorizontalSlot.right: [],
      HorizontalSlot.center: [],
      HorizontalSlot.left: [],
    };

    if (headerMode != PageHeaderMode.none) {
      if (headerRightText.trim().isNotEmpty) {
        headerSlots[HorizontalSlot.right]!.add(isAr ? 'نص مخصص' : 'Custom text');
      }
      if (headerText.trim().isNotEmpty) {
        headerSlots[HorizontalSlot.center]!.add(isAr ? 'نص مخصص' : 'Custom text');
      }
      if (headerLeftText.trim().isNotEmpty) {
        headerSlots[HorizontalSlot.left]!.add(isAr ? 'نص مخصص' : 'Custom text');
      }
    }
    if (includeDateTimeFooter) {
      headerSlots[dateTimeAlignment]!
          .add(isAr ? 'التاريخ والوقت' : 'Date & Time');
    }
    if (hasHeaderLogo) {
      final logoSlot = switch (customLogoPlacement) {
        CustomLogoPlacement.topRight => HorizontalSlot.right,
        CustomLogoPlacement.topLeft => HorizontalSlot.left,
        _ => HorizontalSlot.center,
      };
      final overflowTag = isHeaderLogoOverflowActive
          ? (isAr ? ' (متجاوز لأسفل رأس الصفحة)' : ' (overflows downward)')
          : '';
      headerSlots[logoSlot]!.add(
        (isAr ? 'لوجو ${headerLogoSizeMm.round()}مم' : 'Logo ${headerLogoSizeMm.round()}mm') +
            overflowTag,
      );
    }

    if (footerRightText.trim().isNotEmpty) {
      footerSlots[HorizontalSlot.right]!.add(isAr ? 'نص مخصص' : 'Custom text');
    }
    if (footerCenterText.trim().isNotEmpty) {
      footerSlots[HorizontalSlot.center]!.add(isAr ? 'نص مخصص' : 'Custom text');
    }
    if (footerLeftText.trim().isNotEmpty) {
      footerSlots[HorizontalSlot.left]!.add(isAr ? 'نص مخصص' : 'Custom text');
    }
    if (hasCustomFooterWebsite) {
      footerSlots[footerWebsiteAlignment]!
          .add(isAr ? 'موقع إلكتروني' : 'Website URL');
    }
    if (autoNumberPages) {
      footerSlots[pageNumberAlignment]!
          .add(isAr ? 'رقم الصفحة' : 'Page number');
    }
    if (hasFooterQrCode) {
      final qrSource = hasFooterQrImage
          ? (isAr ? 'صورة QR' : 'QR image')
          : 'QR';
      final overflowTag = isFooterQrOverflowActive
          ? (isAr ? ' (متجاوز لأعلى تذييل الصفحة)' : ' (overflows upward)')
          : '';
      footerSlots[footerQrAlignment]!.add(
        '$qrSource ${footerQrSizeMm.round()}${isAr ? 'مم' : 'mm'}$overflowTag',
      );
    }

    final available = <String>[];
    final unavailable = <String>[];

    String slotName(HorizontalSlot s) => switch (s) {
          HorizontalSlot.right => isAr ? 'اليمين' : 'Right',
          HorizontalSlot.center => isAr ? 'المنتصف' : 'Center',
          HorizontalSlot.left => isAr ? 'اليسار' : 'Left',
        };

    // Header availability summary
    final emptyHdr = HorizontalSlot.values
        .where((s) => headerSlots[s]!.isEmpty)
        .map(slotName)
        .toList();
    if (emptyHdr.isNotEmpty) {
      available.add(
        isAr
            ? 'خانات رأس الصفحة المتاحة (فارغة): ${emptyHdr.join('، ')}'
            : 'Available (empty) header slots: ${emptyHdr.join(', ')}',
      );
    } else {
      unavailable.add(
        isAr
            ? 'جميع خانات رأس الصفحة (يمين / منتصف / يسار) مشغولة حالياً'
            : 'All header slots (Right / Center / Left) are currently occupied',
      );
    }

    // Footer availability summary
    final emptyFtr = HorizontalSlot.values
        .where((s) => footerSlots[s]!.isEmpty)
        .map(slotName)
        .toList();
    if (emptyFtr.isNotEmpty) {
      available.add(
        isAr
            ? 'خانات تذييل الصفحة المتاحة (فارغة): ${emptyFtr.join('، ')}'
            : 'Available (empty) footer slots: ${emptyFtr.join(', ')}',
      );
    } else {
      unavailable.add(
        isAr
            ? 'جميع خانات تذييل الصفحة (يمين / منتصف / يسار) مشغولة حالياً'
            : 'All footer slots (Right / Center / Left) are currently occupied',
      );
    }

    // Logo downward overflow availability rule
    if (hasHeaderLogo) {
      if (customLogoPlacement == CustomLogoPlacement.topCenter) {
        available.add(
          allowHeaderLogoOverflow
              ? (isAr
                  ? 'تجاوز اللوجو لأسفل رأس الصفحة متاح ومفعّل (لأنه في المنتصف — ${headerLogoSizeMm.round()} مم)'
                  : 'Downward logo overflow is available & active (centered — ${headerLogoSizeMm.round()} mm)')
              : (isAr
                  ? 'تجاوز اللوجو لأسفل رأس الصفحة متاح (في المنتصف) ويمكنك تفعيله عند الحاجة'
                  : 'Downward logo overflow is available (centered) if you enable it'),
        );
      } else {
        unavailable.add(
          isAr
              ? 'تجاوز حجم اللوجو لأسفل رأس الصفحة غير متاح عند وضعه في ${slotName(customLogoPlacement == CustomLogoPlacement.topRight ? HorizontalSlot.right : HorizontalSlot.left)} — متاح فقط عند اختيار "أعلى منتصف"'
              : 'Downward logo overflow is unavailable on Left/Right — available only when placed at Top Center',
        );
      }
    }

    // Footer QR availability rules
    if (includeFooterQrCode && !hasCustomFooterWebsite && !hasFooterQrImage) {
      unavailable.add(
        isAr
            ? 'QR Code مفعّل لكنه غير متاح حالياً: أضف رابط موقع أو اختر صورة QR'
            : 'QR Code is ON but unavailable: enter a website URL or pick a QR image',
      );
    } else if (hasFooterQrCode) {
      if (smartReflowLayout) {
        available.add(
          isFooterQrOverflowActive
              ? (isAr
                  ? 'تجاوز QR Code لأعلى تذييل الصفحة متاح (${slotName(footerQrAlignment)} — ${footerQrSizeMm.round()} مم) ويتقلص تلقائياً في الصفحات المزدحمة'
                  : 'Upward QR overflow is available (${slotName(footerQrAlignment)} — ${footerQrSizeMm.round()} mm) and auto-fits on dense pages')
              : (isAr
                  ? 'QR Code مفعّل داخل تذييل الصفحة (${slotName(footerQrAlignment)})'
                  : 'QR Code active inside footer (${slotName(footerQrAlignment)})'),
        );
      } else {
        unavailable.add(
          isAr
              ? 'تجاوز QR Code لأعلى تذييل الصفحة غير متاح في وضع "الصفحة الأصلية" حفاظاً على التنسيق الأصلي'
              : 'Upward QR overflow is unavailable in Original Layout mode to protect layout',
        );
      }
    }

    // Cover page availability
    if (includeCoverPage) {
      if (hasCoverContent) {
        available.add(
          coverImagePath.trim().isNotEmpty && coverImageFullPage
              ? (isAr
                  ? 'صفحة البداية (غلاف مخصص بصورة كامل الصفحة) جاهزة ومتاحة'
                  : 'Custom cover page (full-page image) is ready')
              : (isAr
                  ? 'صفحة البداية (غلاف مخصص) جاهزة ومتاحة'
                  : 'Custom cover page is ready'),
        );
      } else {
        unavailable.add(
          isAr
              ? 'صفحة البداية (الغلاف) مفعّلة ولكن لم يتم اختيار صورة أو عنوان بعد'
              : 'Cover page is enabled but has no image or title yet',
        );
      }
    }

    // Multi-item stacking reminders per slot
    for (final s in HorizontalSlot.values) {
      if (headerSlots[s]!.length >= 2) {
        unavailable.add(
          isAr
              ? 'تنبيه: خانة رأس الصفحة (${slotName(s)}) تحتوي على أكثر من عنصر (${headerSlots[s]!.join(' + ')})'
              : 'Note: Header ${slotName(s)} has multiple stacked items (${headerSlots[s]!.join(' + ')})',
        );
      }
      if (footerSlots[s]!.length >= 2) {
        unavailable.add(
          isAr
              ? 'تنبيه: خانة تذييل الصفحة (${slotName(s)}) تحتوي على أكثر من عنصر (${footerSlots[s]!.join(' + ')})'
              : 'Note: Footer ${slotName(s)} has multiple stacked items (${footerSlots[s]!.join(' + ')})',
        );
      }
    }

    return FormattingAvailabilityReport(
      headerSlots: headerSlots,
      footerSlots: footerSlots,
      availableNotes: available,
      unavailableNotes: unavailable,
    );
  }

  ExportFormattingOptions applyTemplate(DocumentTemplate newTemplate) {
    return switch (newTemplate) {
      DocumentTemplate.smartReport => copyWith(
          template: newTemplate,
          smartReflowLayout: true,
          styleHeadingsColorUnderline: true,
          headingColorHex: newTemplate.defaultHeadingColorHex,
          bodyFontSizePt: 11.0,
          lineSpacing: 1.3,
          marginMm: 16.0,
          addPageBorder: false,
        ),
      DocumentTemplate.geminiBanner => copyWith(
          template: newTemplate,
          smartReflowLayout: true,
          styleHeadingsColorUnderline: true,
          headingColorHex: newTemplate.defaultHeadingColorHex,
          bodyFontSizePt: 11.5,
          lineSpacing: 1.35,
          marginMm: 16.0,
          addPageBorder: false,
        ),
      DocumentTemplate.classicFormal => copyWith(
          template: newTemplate,
          smartReflowLayout: true,
          styleHeadingsColorUnderline: false,
          headingColorHex: newTemplate.defaultHeadingColorHex,
          bodyFontSizePt: 11.5,
          lineSpacing: 1.4,
          marginMm: 18.0,
          addPageBorder: true,
          pageBorderColorHex: '1F2937',
          autoNumberPages: true,
        ),
      DocumentTemplate.academicNotes => copyWith(
          template: newTemplate,
          smartReflowLayout: true,
          styleHeadingsColorUnderline: true,
          headingColorHex: newTemplate.defaultHeadingColorHex,
          bodyFontSizePt: 11.5,
          lineSpacing: 1.5,
          marginMm: 17.0,
          addPageBorder: false,
        ),
      DocumentTemplate.compactPrint => copyWith(
          template: newTemplate,
          smartReflowLayout: true,
          styleHeadingsColorUnderline: false,
          headingColorHex: newTemplate.defaultHeadingColorHex,
          bodyFontSizePt: 9.5,
          lineSpacing: 1.15,
          marginMm: 10.0,
          addPageBorder: false,
        ),
      DocumentTemplate.originalFast => copyWith(
          template: newTemplate,
          smartReflowLayout: false,
          styleHeadingsColorUnderline: false,
          headingColorHex: newTemplate.defaultHeadingColorHex,
          bodyFontSizePt: 11.0,
          lineSpacing: 1.2,
          marginMm: 14.0,
          addPageBorder: false,
        ),
    };
  }

  ExportFormattingOptions copyWith({
    bool? smartReflowLayout,
    DocumentTemplate? template,
    double? bodyFontSizePt,
    double? lineSpacing,
    HorizontalSlot? titleAlignment,
    PaperSizeOption? paperSize,
    PageOrientationOption? orientation,
    double? marginMm,
    double? footerHeightMm,
    PageHeaderMode? headerMode,
    String? headerText,
    String? headerRightText,
    String? headerLeftText,
    bool? includeSourceImages,
    String? arabicFontFamily,
    bool? styleHeadingsColorUnderline,
    String? headingColorHex,
    String? pageBorderColorHex,
    String? watermarkText,
    String? customLogoPath,
    CustomLogoPlacement? customLogoPlacement,
    double? headerLogoSizeMm,
    bool? allowHeaderLogoOverflow,
    HorizontalSlot? footerAlignment,
    HorizontalSlot? pageNumberAlignment,
    HorizontalSlot? dateTimeAlignment,
    bool? autoNumberPages,
    ParagraphListStyle? paragraphListStyle,
    bool? addPageBorder,
    bool? includeDateTimeFooter,
    String? customFooterWebsite,
    HorizontalSlot? footerWebsiteAlignment,
    String? footerRightText,
    String? footerCenterText,
    String? footerLeftText,
    bool? includeFooterQrCode,
    String? footerQrImagePath,
    HorizontalSlot? footerQrAlignment,
    double? footerQrSizeMm,
    bool? allowFooterQrOverflow,
    bool? includeCoverPage,
    String? coverImagePath,
    bool? coverImageFullPage,
    String? coverTitle,
    String? coverSubtitle,
  }) {
    return ExportFormattingOptions(
      smartReflowLayout: smartReflowLayout ?? this.smartReflowLayout,
      template: template ?? this.template,
      bodyFontSizePt: bodyFontSizePt ?? this.bodyFontSizePt,
      lineSpacing: lineSpacing ?? this.lineSpacing,
      titleAlignment: titleAlignment ?? this.titleAlignment,
      paperSize: paperSize ?? this.paperSize,
      orientation: orientation ?? this.orientation,
      marginMm: marginMm ?? this.marginMm,
      footerHeightMm: footerHeightMm ?? this.footerHeightMm,
      headerMode: headerMode ?? this.headerMode,
      headerText: headerText ?? this.headerText,
      headerRightText: headerRightText ?? this.headerRightText,
      headerLeftText: headerLeftText ?? this.headerLeftText,
      includeSourceImages: includeSourceImages ?? this.includeSourceImages,
      arabicFontFamily: arabicFontFamily ?? this.arabicFontFamily,
      styleHeadingsColorUnderline:
          styleHeadingsColorUnderline ?? this.styleHeadingsColorUnderline,
      headingColorHex: headingColorHex ?? this.headingColorHex,
      pageBorderColorHex: pageBorderColorHex ?? this.pageBorderColorHex,
      watermarkText: watermarkText ?? this.watermarkText,
      customLogoPath: customLogoPath ?? this.customLogoPath,
      customLogoPlacement: customLogoPlacement ?? this.customLogoPlacement,
      headerLogoSizeMm: headerLogoSizeMm ?? this.headerLogoSizeMm,
      allowHeaderLogoOverflow:
          allowHeaderLogoOverflow ?? this.allowHeaderLogoOverflow,
      footerAlignment: footerAlignment ?? this.footerAlignment,
      pageNumberAlignment: pageNumberAlignment ?? this.pageNumberAlignment,
      dateTimeAlignment: dateTimeAlignment ?? this.dateTimeAlignment,
      autoNumberPages: autoNumberPages ?? this.autoNumberPages,
      paragraphListStyle: paragraphListStyle ?? this.paragraphListStyle,
      addPageBorder: addPageBorder ?? this.addPageBorder,
      includeDateTimeFooter:
          includeDateTimeFooter ?? this.includeDateTimeFooter,
      customFooterWebsite: customFooterWebsite ?? this.customFooterWebsite,
      footerWebsiteAlignment:
          footerWebsiteAlignment ?? this.footerWebsiteAlignment,
      footerRightText: footerRightText ?? this.footerRightText,
      footerCenterText: footerCenterText ?? this.footerCenterText,
      footerLeftText: footerLeftText ?? this.footerLeftText,
      includeFooterQrCode: includeFooterQrCode ?? this.includeFooterQrCode,
      footerQrImagePath: footerQrImagePath ?? this.footerQrImagePath,
      footerQrAlignment: footerQrAlignment ?? this.footerQrAlignment,
      footerQrSizeMm: footerQrSizeMm ?? this.footerQrSizeMm,
      allowFooterQrOverflow:
          allowFooterQrOverflow ?? this.allowFooterQrOverflow,
      includeCoverPage: includeCoverPage ?? this.includeCoverPage,
      coverImagePath: coverImagePath ?? this.coverImagePath,
      coverImageFullPage: coverImageFullPage ?? this.coverImageFullPage,
      coverTitle: coverTitle ?? this.coverTitle,
      coverSubtitle: coverSubtitle ?? this.coverSubtitle,
    );
  }

  Map<String, dynamic> toJson() => {
        'smartReflowLayout': smartReflowLayout,
        'template': template.name,
        'bodyFontSizePt': bodyFontSizePt,
        'lineSpacing': lineSpacing,
        'titleAlignment': titleAlignment.name,
        'paperSize': paperSize.name,
        'orientation': orientation.name,
        'marginMm': marginMm,
        'footerHeightMm': footerHeightMm,
        'headerMode': headerMode.name,
        'headerText': headerText,
        'headerRightText': headerRightText,
        'headerLeftText': headerLeftText,
        'includeSourceImages': includeSourceImages,
        'arabicFontFamily': arabicFontFamily,
        'styleHeadingsColorUnderline': styleHeadingsColorUnderline,
        'headingColorHex': headingColorHex,
        'pageBorderColorHex': pageBorderColorHex,
        'watermarkText': watermarkText,
        'customLogoPath': customLogoPath,
        'customLogoPlacement': customLogoPlacement.name,
        'headerLogoSizeMm': headerLogoSizeMm,
        'allowHeaderLogoOverflow': allowHeaderLogoOverflow,
        'footerAlignment': footerAlignment.name,
        'pageNumberAlignment': pageNumberAlignment.name,
        'dateTimeAlignment': dateTimeAlignment.name,
        'autoNumberPages': autoNumberPages,
        'paragraphListStyle': paragraphListStyle.name,
        'addPageBorder': addPageBorder,
        'includeDateTimeFooter': includeDateTimeFooter,
        'customFooterWebsite': customFooterWebsite,
        'footerWebsiteAlignment': footerWebsiteAlignment.name,
        'footerRightText': footerRightText,
        'footerCenterText': footerCenterText,
        'footerLeftText': footerLeftText,
        'includeFooterQrCode': includeFooterQrCode,
        'footerQrImagePath': footerQrImagePath,
        'footerQrAlignment': footerQrAlignment.name,
        'footerQrSizeMm': footerQrSizeMm,
        'allowFooterQrOverflow': allowFooterQrOverflow,
        'includeCoverPage': includeCoverPage,
        'coverImagePath': coverImagePath,
        'coverImageFullPage': coverImageFullPage,
        'coverTitle': coverTitle,
        'coverSubtitle': coverSubtitle,
        'mandatoryFooterText': mandatoryFooterText,
      };

  factory ExportFormattingOptions.fromJson(Map<String, dynamic> json) {
    return ExportFormattingOptions(
      smartReflowLayout: json['smartReflowLayout'] != false,
      template: DocumentTemplate.values.firstWhere(
        (e) => e.name == json['template'],
        orElse: () => DocumentTemplate.smartReport,
      ),
      bodyFontSizePt:
          ((json['bodyFontSizePt'] as num?)?.toDouble() ?? 11.0).clamp(6.0, 24.0),
      lineSpacing:
          ((json['lineSpacing'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 2.5),
      titleAlignment: HorizontalSlot.values.firstWhere(
        (e) => e.name == json['titleAlignment'],
        orElse: () => HorizontalSlot.center,
      ),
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
      headerRightText: (json['headerRightText'] as String?) ?? '',
      headerLeftText: (json['headerLeftText'] as String?) ?? '',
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
      headerLogoSizeMm: (json['headerLogoSizeMm'] as num?)?.toDouble() ?? 16.0,
      allowHeaderLogoOverflow: json['allowHeaderLogoOverflow'] != false,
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
        orElse: () => HorizontalSlot.left,
      ),
      autoNumberPages: json['autoNumberPages'] == true,
      paragraphListStyle: ParagraphListStyle.values.firstWhere(
        (e) => e.name == json['paragraphListStyle'],
        orElse: () => ParagraphListStyle.none,
      ),
      addPageBorder: json['addPageBorder'] == true,
      includeDateTimeFooter: json['includeDateTimeFooter'] == true,
      customFooterWebsite: (json['customFooterWebsite'] as String?) ?? '',
      footerWebsiteAlignment: HorizontalSlot.values.firstWhere(
        (e) => e.name == json['footerWebsiteAlignment'],
        orElse: () => HorizontalSlot.center,
      ),
      footerRightText: (json['footerRightText'] as String?) ?? '',
      footerCenterText: (json['footerCenterText'] as String?) ?? '',
      footerLeftText: (json['footerLeftText'] as String?) ?? '',
      includeFooterQrCode: json['includeFooterQrCode'] == true,
      footerQrImagePath: (json['footerQrImagePath'] as String?) ?? '',
      footerQrAlignment: HorizontalSlot.values.firstWhere(
        (e) => e.name == json['footerQrAlignment'],
        orElse: () => HorizontalSlot.right,
      ),
      footerQrSizeMm: (json['footerQrSizeMm'] as num?)?.toDouble() ?? 14.0,
      allowFooterQrOverflow: json['allowFooterQrOverflow'] != false,
      includeCoverPage: json['includeCoverPage'] == true,
      coverImagePath: (json['coverImagePath'] as String?) ?? '',
      coverImageFullPage: json['coverImageFullPage'] != false,
      coverTitle: (json['coverTitle'] as String?) ?? '',
      coverSubtitle: (json['coverSubtitle'] as String?) ?? '',
    );
  }
}

class FormattingAvailabilityReport {
  const FormattingAvailabilityReport({
    required this.headerSlots,
    required this.footerSlots,
    required this.availableNotes,
    required this.unavailableNotes,
  });

  final Map<HorizontalSlot, List<String>> headerSlots;
  final Map<HorizontalSlot, List<String>> footerSlots;
  final List<String> availableNotes;
  final List<String> unavailableNotes;
}

class NamedFormattingPreset {
  const NamedFormattingPreset({
    required this.id,
    required this.name,
    required this.formatting,
    required this.createdAtIso,
  });

  final String id;
  final String name;
  final ExportFormattingOptions formatting;
  final String createdAtIso;

  NamedFormattingPreset copyWith({
    String? id,
    String? name,
    ExportFormattingOptions? formatting,
    String? createdAtIso,
  }) {
    return NamedFormattingPreset(
      id: id ?? this.id,
      name: name ?? this.name,
      formatting: formatting ?? this.formatting,
      createdAtIso: createdAtIso ?? this.createdAtIso,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAtIso': createdAtIso,
        'formatting': formatting.toJson(),
      };

  factory NamedFormattingPreset.fromJson(Map<String, dynamic> json) {
    final fmtMap = json['formatting'];
    return NamedFormattingPreset(
      id: (json['id'] as String?)?.trim().isNotEmpty == true
          ? (json['id'] as String).trim()
          : DateTime.now().microsecondsSinceEpoch.toString(),
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? (json['name'] as String).trim()
          : 'Preset',
      createdAtIso: (json['createdAtIso'] as String?) ??
          DateTime.now().toIso8601String(),
      formatting: fmtMap is Map<String, dynamic>
          ? ExportFormattingOptions.fromJson(fmtMap)
          : const ExportFormattingOptions(),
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

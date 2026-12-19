enum ExportLayoutMode { flow, exactPosition }

enum ExportFormat { docx, pdf, image }

class ExportOptions {
  const ExportOptions({
    this.mode = ExportLayoutMode.flow,
    this.format = ExportFormat.docx,
    this.preserveLineBreaks = true,
    this.arabicFontFamily = 'Arial',
    this.arabicLocale = 'ar-EG',
    this.embedImages = true,
  });

  final ExportLayoutMode mode;
  final ExportFormat format;
  final bool preserveLineBreaks;
  final String arabicFontFamily;
  final String arabicLocale; // 'ar-EG' | 'ar-SA'
  final bool embedImages;
}

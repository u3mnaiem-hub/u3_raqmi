import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../../../core/utils/box_converter.dart';
import '../../documents/domain/models/layout_models.dart';
import '../../export/data/pdf_export_service.dart';
import '../../export/domain/export_options.dart';

/// Full-screen, zoomable preview of the exact final exported PDF page.
class ExportPreviewScreen extends StatelessWidget {
  const ExportPreviewScreen({
    super.key,
    required this.documentTitle,
    required this.pages,
    required this.options,
  });

  final String documentTitle;
  final List<PageLayout> pages;
  final ExportOptions options;

  /// Generates a realistic sample page for live preview inside Settings.
  static List<PageLayout> samplePages() {
    return [
      PageLayout(
        widthPx: 2480,
        heightPx: 3508,
        readingDirection: 'rtl',
        overallConfidence: 1.0,
        engineUsed: 'preview',
        blocks: const [
          OcrBlock(
            id: 'preview_title',
            type: BlockType.heading,
            fontSizeClass: FontSizeClass.title,
            direction: 'rtl',
            box: NormalizedBox(left: 0.05, top: 0.05, right: 0.95, bottom: 0.12),
            lines: [
              OcrLine(
                text: 'عنوان المستند الرئيسي',
                direction: 'rtl',
                box: NormalizedBox(
                  left: 0.05,
                  top: 0.05,
                  right: 0.95,
                  bottom: 0.12,
                ),
              ),
            ],
          ),
          OcrBlock(
            id: 'preview_h2',
            type: BlockType.heading,
            fontSizeClass: FontSizeClass.large,
            direction: 'rtl',
            box: NormalizedBox(left: 0.05, top: 0.15, right: 0.95, bottom: 0.21),
            lines: [
              OcrLine(
                text: 'أولاً: عنوان فرعي توضيحي',
                direction: 'rtl',
                box: NormalizedBox(
                  left: 0.05,
                  top: 0.15,
                  right: 0.95,
                  bottom: 0.21,
                ),
              ),
            ],
          ),
          OcrBlock(
            id: 'preview_p1',
            type: BlockType.paragraph,
            fontSizeClass: FontSizeClass.normal,
            direction: 'rtl',
            box: NormalizedBox(left: 0.05, top: 0.23, right: 0.95, bottom: 0.38),
            lines: [
              OcrLine(
                text:
                    'هذا نص تجريبي لمعاينة شكل الصفحة النهائية كما ستظهر بعد التصدير، شاملاً حجم الخط والمسافة بين السطور والهوامش والإطار ورأس الصفحة وتذييل الصفحة وموضع العنوان.',
                direction: 'rtl',
                box: NormalizedBox(
                  left: 0.05,
                  top: 0.23,
                  right: 0.95,
                  bottom: 0.38,
                ),
              ),
            ],
          ),
          OcrBlock(
            id: 'preview_p2',
            type: BlockType.paragraph,
            fontSizeClass: FontSizeClass.normal,
            direction: 'rtl',
            box: NormalizedBox(left: 0.05, top: 0.40, right: 0.95, bottom: 0.52),
            lines: [
              OcrLine(
                text:
                    'يمكنك تكبير الصفحة وتصغيرها هنا للتأكد من دقة التنسيق والخطوط قبل الحفظ أو المشاركة النهائية.',
                direction: 'rtl',
                box: NormalizedBox(
                  left: 0.05,
                  top: 0.40,
                  right: 0.95,
                  bottom: 0.52,
                ),
              ),
            ],
          ),
          OcrBlock(
            id: 'preview_note',
            type: BlockType.annotation,
            fontSizeClass: FontSizeClass.normal,
            direction: 'rtl',
            box: NormalizedBox(left: 0.05, top: 0.55, right: 0.95, bottom: 0.64),
            lines: [
              OcrLine(
                text: 'ملاحظة: يظهر هذا الصندوق فقط عند اختيار قالب يدعم الملاحظات.',
                direction: 'rtl',
                box: NormalizedBox(
                  left: 0.05,
                  top: 0.55,
                  right: 0.95,
                  bottom: 0.64,
                ),
              ),
            ],
          ),
        ],
      ),
    ];
  }

  Future<Uint8List> _build() {
    return PdfExportService().buildPdfBytes(
      documentTitle: documentTitle,
      pages: pages,
      options: options,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    return Scaffold(
      appBar: AppBar(
        title: Text(
          isAr ? 'معاينة الصفحة قبل التصدير' : 'Full-Screen Export Preview',
        ),
      ),
      body: PdfPreview(
        build: (_) => _build(),
        canChangePageFormat: false,
        canChangeOrientation: false,
        canDebug: false,
        allowPrinting: true,
        allowSharing: true,
        pdfFileName: '${documentTitle.replaceAll(RegExp(r'\s+'), '_')}.pdf',
        loadingWidget: const Center(child: CircularProgressIndicator()),
      ),
    );
  }
}

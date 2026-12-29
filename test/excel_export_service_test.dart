import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:u3_raqmi/core/utils/box_converter.dart';
import 'package:u3_raqmi/features/documents/domain/models/layout_models.dart';
import 'package:u3_raqmi/features/export/data/excel_export_service.dart';
import 'package:u3_raqmi/features/export/domain/export_options.dart';

void main() {
  test('ExcelExportService builds valid RTL xlsx with table and footer', () {
    final service = ExcelExportService();
    const page = PageLayout(
      widthPx: 1000,
      heightPx: 1414,
      readingDirection: 'rtl',
      blocks: [
        OcrBlock(
          id: 'h1',
          type: BlockType.heading,
          box: NormalizedBox(left: 0.05, top: 0.01, right: 0.95, bottom: 0.06),
          direction: 'rtl',
          alignment: TextAlignment.right,
          lines: [
            OcrLine(
              text: 'كشف الدرجات',
              box: NormalizedBox(
                left: 0.05,
                top: 0.01,
                right: 0.95,
                bottom: 0.06,
              ),
              direction: 'rtl',
            ),
          ],
        ),
        OcrBlock(
          id: 't1',
          type: BlockType.table,
          box: NormalizedBox(left: 0.05, top: 0.1, right: 0.95, bottom: 0.4),
          direction: 'rtl',
          alignment: TextAlignment.right,
          tableData: TableData(
            rows: 2,
            columns: 2,
            cells: [
              TableCellData(row: 0, col: 0, text: 'الاسم'),
              TableCellData(row: 0, col: 1, text: 'الدرجة'),
              TableCellData(row: 1, col: 0, text: 'أحمد'),
              TableCellData(row: 1, col: 1, text: '95'),
            ],
          ),
        ),
      ],
    );

    final bytes = service.generateXlsxBytes(
      documentTitle: 'درجات',
      pages: const [page],
      options: const ExportOptions(format: ExportFormat.xlsx),
    );

    final archive = ZipDecoder().decodeBytes(bytes);
    final paths = archive.files.map((f) => f.name).toSet();
    expect(paths, contains('[Content_Types].xml'));
    expect(paths, contains('xl/workbook.xml'));
    expect(paths, contains('xl/styles.xml'));
    expect(paths, contains('xl/worksheets/sheet1.xml'));

    final sheetFile =
        archive.files.firstWhere((f) => f.name == 'xl/worksheets/sheet1.xml');
    final sheetXml = utf8.decode(sheetFile.content as List<int>);
    expect(sheetXml, contains('rightToLeft="1"'));
    expect(sheetXml, contains('كشف الدرجات'));
    expect(sheetXml, contains('الاسم'));
    expect(sheetXml, contains('t="n"><v>95</v>'));
    expect(sheetXml, contains(ExportFormattingOptions.mandatoryFooterText));
  });
}

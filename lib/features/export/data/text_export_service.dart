import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../documents/domain/models/layout_models.dart';
import '../domain/export_options.dart';

/// Bonus plain-text (.txt) and Markdown (.md) exporters preserving original
/// line breaks or smart reflow, plus the mandatory U3M OCR Degitizer App footer.
class TextExportService {
  Future<File> exportTxt({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) async {
    final sb = StringBuffer();
    final keepBreaks =
        !options.formatting.smartReflowLayout && options.preserveLineBreaks;

    for (var pi = 0; pi < pages.length; pi++) {
      final page = pages[pi];
      for (final block in page.blocks) {
        if (block.isVisualRegion) continue;
        final text = block.plainText(preserveLineBreaks: keepBreaks).trim();
        if (text.isEmpty) continue;
        sb.writeln(text);
        sb.writeln();
      }
      if (pi < pages.length - 1) {
        sb.writeln('---');
        sb.writeln();
      }
    }
    sb.writeln(ExportFormattingOptions.mandatoryFooterText);

    final dir = await getApplicationDocumentsDirectory();
    final safeName =
        documentTitle.replaceAll(RegExp(r'[^\w\u0600-\u06FF-]+'), '_');
    final file = File(
      '${dir.path}/${safeName}_${DateTime.now().millisecondsSinceEpoch}.txt',
    );
    await file.writeAsString(sb.toString(), flush: true);
    return file;
  }

  Future<File> exportMarkdown({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) async {
    final sb = StringBuffer();
    final keepBreaks =
        !options.formatting.smartReflowLayout && options.preserveLineBreaks;

    for (var pi = 0; pi < pages.length; pi++) {
      final page = pages[pi];
      for (final block in page.blocks) {
        if (block.isVisualRegion) continue;
        if (block.type == BlockType.table && block.tableData != null) {
          final t = block.tableData!;
          final grid = List.generate(
            t.rows,
            (_) => List.filled(t.columns, ''),
          );
          for (final c in t.cells) {
            if (c.row < t.rows && c.col < t.columns) {
              grid[c.row][c.col] = c.text.replaceAll('|', '\\|');
            }
          }
          for (var r = 0; r < grid.length; r++) {
            sb.writeln('| ${grid[r].join(' | ')} |');
            if (r == 0) {
              sb.writeln('| ${List.filled(t.columns, '---').join(' | ')} |');
            }
          }
          sb.writeln();
          continue;
        }

        final text = block.plainText(preserveLineBreaks: keepBreaks).trim();
        if (text.isEmpty) continue;
        if (block.type == BlockType.heading) {
          sb.writeln('## $text');
        } else if (block.type == BlockType.listItem) {
          sb.writeln('- $text');
        } else {
          sb.writeln(text);
        }
        sb.writeln();
      }
    }
    sb.writeln('---');
    sb.writeln('*${ExportFormattingOptions.mandatoryFooterText}*');

    final dir = await getApplicationDocumentsDirectory();
    final safeName =
        documentTitle.replaceAll(RegExp(r'[^\w\u0600-\u06FF-]+'), '_');
    final file = File(
      '${dir.path}/${safeName}_${DateTime.now().millisecondsSinceEpoch}.md',
    );
    await file.writeAsString(sb.toString(), flush: true);
    return file;
  }
}

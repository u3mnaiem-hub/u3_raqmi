import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/security/secure_key_storage.dart';
import '../../documents/domain/models/layout_models.dart';
import '../domain/export_options.dart';
import 'dart_docx_fallback.dart';

/// Exports documents to DOCX using the Firebase Cloud Functions `docx` library
/// (highest RTL/bidi fidelity). Falls back to [DartDocxFallback] only when offline.
class ExportService {
  ExportService({
    required this.keyStorage,
    http.Client? client,
    DartDocxFallback? offlineFallback,
  })  : _client = client ?? http.Client(),
        _offlineFallback = offlineFallback ?? DartDocxFallback();

  final SecureKeyStorage keyStorage;
  final http.Client _client;
  final DartDocxFallback _offlineFallback;

  Future<File> exportDocx({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) async {
    Uint8List bytes;
    try {
      bytes = await _generateViaCloud(
        documentTitle: documentTitle,
        pages: pages,
        options: options,
      );
    } catch (_) {
      bytes = _offlineFallback.generateMinimalDocx(
        documentTitle: documentTitle,
        pages: pages,
        options: options,
      );
    }

    final dir = await getApplicationDocumentsDirectory();
    final safeName = documentTitle.replaceAll(RegExp(r'[^\w\u0600-\u06FF-]+'), '_');
    final file = File('${dir.path}/${safeName}_${DateTime.now().millisecondsSinceEpoch}.docx');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<Uint8List> _generateViaCloud({
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) async {
    final baseUrl =
        await keyStorage.readBackendUrl() ?? AppConstants.defaultBackendBaseUrl;

    final response = await _client
        .post(
          Uri.parse('$baseUrl/exportDocx'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'title': documentTitle,
            'mode': options.mode.name,
            'preserveLineBreaks': options.preserveLineBreaks,
            'arabicFontFamily': options.arabicFontFamily,
            'arabicLocale': options.arabicLocale,
            'pages': pages.map((p) => p.toJson()).toList(),
          }),
        )
        .timeout(const Duration(seconds: 60));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Cloud DOCX export failed: HTTP ${response.statusCode}');
    }
    return response.bodyBytes;
  }
}

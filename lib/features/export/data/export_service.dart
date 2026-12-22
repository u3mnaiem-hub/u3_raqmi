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
import 'pdf_export_service.dart';

/// Exports documents to DOCX:
/// - Uses Firebase Cloud Functions (`docx` npm library) if configured.
/// - Otherwise generates immediately (0ms delay!) offline via [DartDocxFallback]
///   with full RTL/bidi support, tables, and Flow/Exact-position modes.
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
    final storedUrl = await keyStorage.readBackendUrl();
    final baseUrl = (storedUrl == null || storedUrl.trim().isEmpty)
        ? AppConstants.defaultBackendBaseUrl
        : storedUrl.trim();
    final hasCustomBackend = (baseUrl.startsWith('https://') ||
            baseUrl.startsWith('http://')) &&
        !baseUrl.contains('YOUR_PROJECT_ID');

    final fmt = options.formatting;
    final pdfSvc = PdfExportService();
    Uint8List? watermarkPng;
    Uint8List? headerLogoPng;
    Uint8List? footerQrPng;
    Uint8List? coverImageBytes;

    if (fmt.customLogoPath.isNotEmpty && File(fmt.customLogoPath).existsSync()) {
      if (fmt.customLogoPlacement == CustomLogoPlacement.watermark) {
        watermarkPng = await pdfSvc.prepareLogoWatermarkPng(fmt.customLogoPath);
      } else if (fmt.customLogoPlacement != CustomLogoPlacement.none) {
        headerLogoPng = await File(fmt.customLogoPath).readAsBytes();
      }
    }
    if (watermarkPng == null && fmt.watermarkText.trim().isNotEmpty) {
      watermarkPng = await pdfSvc.renderDiagonalWatermarkPng(fmt.watermarkText);
    }
    if (fmt.hasFooterQrImage && File(fmt.footerQrImagePath).existsSync()) {
      footerQrPng = await File(fmt.footerQrImagePath).readAsBytes();
    } else if (fmt.includeFooterQrCode && fmt.hasCustomFooterWebsite) {
      footerQrPng = await pdfSvc.renderQrCodePng(fmt.customFooterWebsite);
    }
    if (fmt.includeCoverPage &&
        fmt.coverImagePath.isNotEmpty &&
        File(fmt.coverImagePath).existsSync()) {
      coverImageBytes = await File(fmt.coverImagePath).readAsBytes();
    }

    Uint8List bytes;
    if (hasCustomBackend) {
      try {
        bytes = await _generateViaCloud(
          baseUrl: baseUrl,
          documentTitle: documentTitle,
          pages: pages,
          options: options,
        );
      } catch (_) {
        bytes = _offlineFallback.generateMinimalDocx(
          documentTitle: documentTitle,
          pages: pages,
          options: options,
          watermarkPngBytes: watermarkPng,
          headerLogoPngBytes: headerLogoPng,
          footerQrPngBytes: footerQrPng,
          coverImageBytes: coverImageBytes,
        );
      }
    } else {
      // Zero-wait instant local DOCX generation (no Firebase needed!)
      bytes = _offlineFallback.generateMinimalDocx(
        documentTitle: documentTitle,
        pages: pages,
        options: options,
        watermarkPngBytes: watermarkPng,
        headerLogoPngBytes: headerLogoPng,
        footerQrPngBytes: footerQrPng,
        coverImageBytes: coverImageBytes,
      );
    }

    // Prefer shared external storage directory so Microsoft Word on Android can
    // open the .docx directly in full Read/Write mode instead of Read-Only!
    Directory dir;
    try {
      final ext = await getExternalStorageDirectory();
      dir = ext ?? await getApplicationDocumentsDirectory();
    } catch (_) {
      dir = await getApplicationDocumentsDirectory();
    }
    final outDir = Directory('${dir.path}/U3_Degitizer_Exports');
    if (!outDir.existsSync()) {
      await outDir.create(recursive: true);
    }
    final safeName =
        documentTitle.replaceAll(RegExp(r'[^\w\u0600-\u06FF-]+'), '_');
    final file = File(
      '${outDir.path}/${safeName}_${DateTime.now().millisecondsSinceEpoch}.docx',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<Uint8List> _generateViaCloud({
    required String baseUrl,
    required String documentTitle,
    required List<PageLayout> pages,
    required ExportOptions options,
  }) async {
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
            'formatting': options.formatting.toJson(),
            'pages': pages.map((p) => p.toJson()).toList(),
          }),
        )
        .timeout(const Duration(seconds: 45));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Cloud DOCX export failed: HTTP ${response.statusCode}');
    }
    return response.bodyBytes;
  }
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../../core/constants/app_constants.dart';
import '../../../core/errors/failures.dart';
import '../../../core/security/secure_key_storage.dart';
import '../../documents/domain/models/layout_models.dart';
import '../domain/ocr_engine.dart';
import '../domain/ocr_prompts.dart';

/// Primary OCR engine calling our Firebase Cloud Functions proxy (preferred)
/// or optionally using a user-supplied BYO Gemini key from secure storage.
class GeminiOcrEngine implements OcrEngine {
  GeminiOcrEngine({
    required this.keyStorage,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final SecureKeyStorage keyStorage;
  final http.Client _client;

  @override
  String get engineId => 'gemini';

  @override
  bool get isOfflineFallback => false;

  @override
  Future<OcrEngineResult> runPass1({
    required Uint8List imageBytes,
    required OcrRequestContext context,
  }) async {
    final prompt = OcrPrompts.buildPass1Prompt(context);
    final layout = await _invokeProxy(
      endpoint: '/ocrPass1',
      imageBytes: imageBytes,
      prompt: prompt,
      context: context,
    );
    return OcrEngineResult(layout: layout, engineName: 'gemini-pass1');
  }

  @override
  Future<OcrEngineResult> runPass2Verify({
    required Uint8List imageBytes,
    required PageLayout pass1Layout,
    required OcrRequestContext context,
  }) async {
    final prompt = OcrPrompts.buildPass2VerifyPrompt(
      pass1: pass1Layout,
      ctx: context,
    );
    final layout = await _invokeProxy(
      endpoint: '/ocrPass2',
      imageBytes: imageBytes,
      prompt: prompt,
      context: context,
      previousLayout: pass1Layout,
    );
    return OcrEngineResult(layout: layout, engineName: 'gemini-pass2');
  }

  Future<PageLayout> _invokeProxy({
    required String endpoint,
    required Uint8List imageBytes,
    required String prompt,
    required OcrRequestContext context,
    PageLayout? previousLayout,
  }) async {
    final baseUrl =
        await keyStorage.readBackendUrl() ?? AppConstants.defaultBackendBaseUrl;
    final modelId =
        await keyStorage.readGeminiModel() ?? AppConstants.defaultGeminiModel;
    final byoKey = await keyStorage.readGeminiApiKey();

    final uri = Uri.parse('$baseUrl$endpoint');
    final body = {
      'imageBase64': base64Encode(imageBytes),
      'mimeType': 'image/jpeg',
      'modelId': modelId,
      'prompt': prompt,
      'documentType': context.documentType.name,
      'expectedLanguages': context.expectedLanguages,
      'preserveLineBreaks': context.preserveLineBreaks,
      if (previousLayout != null) 'previousLayout': previousLayout.toJson(),
    };

    final response = await _client
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            if (byoKey != null && byoKey.isNotEmpty) 'X-Gemini-Api-Key': byoKey,
          },
          body: jsonEncode(body),
        )
        .timeout(AppConstants.ocrRequestTimeout);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AppFailure(
        'Gemini OCR proxy returned HTTP ${response.statusCode}: ${response.body}',
        code: 'ocr_http_${response.statusCode}',
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final layoutJson =
        (decoded['layout'] as Map<String, dynamic>?) ?? decoded;
    return PageLayout.fromJson(layoutJson);
  }
}

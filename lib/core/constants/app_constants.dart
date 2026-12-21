class AppConstants {
  static const String appNameAr = 'u3 ocr degitizer';
  static const String appNameEn = 'u3 ocr degitizer';

  // Image preparation thresholds (Section 3 — crisp Arabic dots, fast upload)
  static const int minLongEdgePx = 1800;
  static const int maxLongEdgePx = 2048;
  static const int enhancedJpegQuality = 88;

  // Tiling parameters for dense/large pages
  static const double tileOverlapFraction = 0.125; // 12.5% overlap
  static const int tileTriggerPixelCount = 7500000; // ~7.5 MP

  // OCR pipeline defaults (balanced for speed without triggering Gemini RPM 429)
  static const double wordConfidenceThreshold = 0.78;
  static const int maxOcrConcurrency = 2;
  static const int maxOcrRetries = 4;
  static const Duration ocrRequestTimeout = Duration(seconds: 60);

  // Configurable Gemini model ID (never hardcoded in logic; editable in Settings)
  static const String defaultGeminiModel = 'gemini-3.5-flash';

  // Automatic fallback chain if a saved/selected model ID returns HTTP 404
  static const List<String> fallbackGeminiModels = [
    'gemini-3.5-flash',
    'gemini-3.5-flash-lite',
    'gemini-4-hydrogen',
  ];

  // Optional build-time Gemini API key injected via GitHub Actions Secret
  // (--dart-define=GEMINI_API_KEY=...). Never hardcoded in source code.
  static const String defaultGeminiApiKey = String.fromEnvironment(
    'GEMINI_API_KEY',
    defaultValue: '',
  );

  // Placeholder Firebase Cloud Functions base URL (configure in Settings or --dart-define)
  static const String defaultBackendBaseUrl = String.fromEnvironment(
    'RAQMI_BACKEND_URL',
    defaultValue: 'https://us-central1-YOUR_PROJECT_ID.cloudfunctions.net',
  );
}

# U3 Raqmi (رقمي)

Production-quality Flutter + Firebase Cloud Functions Android app for scanning handwritten or printed Arabic/English documents, reconstructing layout with maximum fidelity, and exporting to Word (`.docx`), PDF, or image.

## Architecture
- **Flutter (Android 8+, minSdk 26)** — Clean architecture, Riverpod, Drift/SQLite, Material 3 (light/dark), Cairo font, Arabic RTL default with English toggle.
- **Image preparation (`lib/features/preprocessing`)** — No hard binarization for AI OCR (preserves thin strokes and Arabic dots / *nuqat*); long edge kept at 2400–3200px, JPEG 92, overlapping horizontal tiles (12.5%) for dense pages.
- **Multi-pass OCR (`lib/features/ocr`)** — Swappable `OcrEngine`:
  1. Primary: Gemini (configurable model ID, temperature 0, structured JSON).
  2. Pass 2: Verification of uncertain & dot-sensitive words.
  3. Pass 3 (optional toggle): Google Cloud Vision `DOCUMENT_TEXT_DETECTION` cross-check.
  4. Offline fallback: Tesseract (`ara+eng`), explicitly labeled low accuracy. **Google ML Kit is intentionally NOT used for Arabic.**
- **Firebase Cloud Functions (`functions/`)** — Secure proxy for Gemini/Vision calls + `docx` npm library generator with proper RTL/bidi OOXML flags (`w:bidi`, `w:rtl`, `szCs`, `bCs`, `ar-EG`/`en-US`).

## Cloud Builds Only
Per workspace hardware protection rules, **never run local Gradle/Flutter/npm builds on this PC**.
Push this folder to GitHub to run `.github/workflows/build_android.yml`, which generates Drift/l10n code, runs unit tests, builds the TypeScript Cloud Functions, and uploads `u3-raqmi-release-apk`.

## Setup
1. Set `GEMINI_API_KEY` as a Firebase Secret / environment variable on Cloud Functions (or enter your optional BYO key in the app's **Settings** screen, stored via `flutter_secure_storage`).
2. Add `assets/tessdata/ara.traineddata` and `eng.traineddata` if bundling the offline Tesseract fallback.
3. Replace `lib/features/ocr/domain/ocr_prompts.dart` with your verbatim Appendix A prompt if needed (the original prompt message ended before Appendix A).

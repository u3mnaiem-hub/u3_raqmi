# Project Rules: U3 Degitizer (`u3_raqmi`)

> [!CRITICAL]
> 1. **NO LOCAL BUILDS:** Never run local Flutter, Gradle, or npm compilation/builds on this PC. All APK builds run on GitHub Actions Cloud CI.
> 2. **NO PUSH / NO BUILD WITHOUT EXPLICIT PERMISSION:** Never execute `git push` or trigger a Cloud build automatically after edits. Always confirm with the user first that they have no further edits and explicitly approve pushing/building.
> 3. **Gemini-Only OCR:** Do not re-introduce offline Tesseract/ML Kit OCR. Always use Gemini Rich Markdown OCR with persistent `SecureKeyStorage` (`encryptedSharedPreferences: true`, `resetOnError: true`) and optional `GEMINI_API_KEY` build-time Secret.
> 4. **Mandatory Export Footer:** Every exported page carries the left-aligned small footer `U3 Degitizer` silently (do not display any mention of the mandatory footer in Settings or About App).

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stores optional Bring-Your-Own-Key credentials and backend overrides safely.
/// API keys are NEVER hardcoded into source code or committed to git.
class SecureKeyStorage {
  SecureKeyStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _kGeminiKey = 'u3_raqmi_gemini_api_key';
  static const _kVisionKey = 'u3_raqmi_vision_api_key';
  static const _kBackendUrl = 'u3_raqmi_backend_url';
  static const _kGeminiModel = 'u3_raqmi_gemini_model';

  Future<String?> readGeminiApiKey() => _storage.read(key: _kGeminiKey);
  Future<void> writeGeminiApiKey(String? value) =>
      _writeOrDelete(_kGeminiKey, value);

  Future<String?> readVisionApiKey() => _storage.read(key: _kVisionKey);
  Future<void> writeVisionApiKey(String? value) =>
      _writeOrDelete(_kVisionKey, value);

  Future<String?> readBackendUrl() => _storage.read(key: _kBackendUrl);
  Future<void> writeBackendUrl(String? value) =>
      _writeOrDelete(_kBackendUrl, value);

  Future<String?> readGeminiModel() => _storage.read(key: _kGeminiModel);
  Future<void> writeGeminiModel(String? value) =>
      _writeOrDelete(_kGeminiModel, value);

  Future<void> _writeOrDelete(String key, String? value) async {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      await _storage.delete(key: key);
    } else {
      await _storage.write(key: key, value: trimmed);
    }
  }
}

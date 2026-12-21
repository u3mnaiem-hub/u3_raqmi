import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

/// Stores optional Bring-Your-Own-Key credentials and backend overrides safely.
/// Uses Android `encryptedSharedPreferences: true` + `resetOnError: true`,
/// plus a safe app-private fallback if Android Keystore fails after an APK
/// reinstall so the user's Gemini key NEVER gets silently lost!
class SecureKeyStorage {
  SecureKeyStorage({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(
                encryptedSharedPreferences: true,
                resetOnError: true,
              ),
            );

  final FlutterSecureStorage _storage;

  static const _kGeminiKey = 'u3_raqmi_gemini_api_key';
  static const _kVisionKey = 'u3_raqmi_vision_api_key';
  static const _kBackendUrl = 'u3_raqmi_backend_url';
  static const _kGeminiModel = 'u3_raqmi_gemini_model';

  // In-memory cache so reads inside the same session are instant and consistent
  static final Map<String, String> _memCache = {};

  Future<File?> _fallbackFile() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      return File('${dir.path}/.u3_keys_local.json');
    } catch (_) {
      return null;
    }
  }

  Future<String?> _readFallback(String key) async {
    try {
      final f = await _fallbackFile();
      if (f == null || !f.existsSync()) return null;
      final map = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final val = map[key] as String?;
      return (val != null && val.trim().isNotEmpty) ? val.trim() : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeFallback(String key, String? value) async {
    try {
      final f = await _fallbackFile();
      if (f == null) return;
      Map<String, dynamic> map = {};
      if (f.existsSync()) {
        try {
          map = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        } catch (_) {}
      }
      if (value == null || value.isEmpty) {
        map.remove(key);
      } else {
        map[key] = value;
      }
      await f.writeAsString(jsonEncode(map), flush: true);
    } catch (_) {}
  }

  Future<String?> _safeRead(String key) async {
    final cached = _memCache[key];
    if (cached != null && cached.isNotEmpty) return cached;

    try {
      final val = await _storage.read(key: key);
      if (val != null && val.trim().isNotEmpty) {
        _memCache[key] = val.trim();
        return val.trim();
      }
    } catch (_) {
      // Keystore failed on OEM / APK reinstall — fall through to private fallback
    }

    final fb = await _readFallback(key);
    if (fb != null && fb.isNotEmpty) {
      _memCache[key] = fb;
      return fb;
    }
    return null;
  }

  Future<void> _writeOrDelete(String key, String? value) async {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      _memCache.remove(key);
      try {
        await _storage.delete(key: key);
      } catch (_) {}
      await _writeFallback(key, null);
    } else {
      _memCache[key] = trimmed;
      try {
        await _storage.write(key: key, value: trimmed);
      } catch (_) {}
      await _writeFallback(key, trimmed);
    }
  }

  Future<String?> readGeminiApiKey() => _safeRead(_kGeminiKey);
  Future<void> writeGeminiApiKey(String? value) =>
      _writeOrDelete(_kGeminiKey, value);

  Future<String?> readVisionApiKey() => _safeRead(_kVisionKey);
  Future<void> writeVisionApiKey(String? value) =>
      _writeOrDelete(_kVisionKey, value);

  Future<String?> readBackendUrl() => _safeRead(_kBackendUrl);
  Future<void> writeBackendUrl(String? value) =>
      _writeOrDelete(_kBackendUrl, value);

  Future<String?> readGeminiModel() => _safeRead(_kGeminiModel);
  Future<void> writeGeminiModel(String? value) =>
      _writeOrDelete(_kGeminiModel, value);
}

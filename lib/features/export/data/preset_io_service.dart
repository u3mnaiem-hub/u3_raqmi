import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../domain/export_options.dart';

/// Serializes and restores portable [NamedFormattingPreset] bundles
/// (`.u3preset.json`) with embedded Base64 assets (header logo, QR image,
/// cover image) so exported presets work cleanly in future app versions
/// or on other devices.
class PresetIoService {
  static const String bundleFormatId = 'u3_degitizer_preset';
  static const int currentSchemaVersion = 1;

  /// Builds a filesystem-safe filename ending in `.u3preset.json`.
  static String buildSafeFileName(String presetName) {
    final cleaned = presetName
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final base = cleaned.isEmpty ? 'u3_preset' : cleaned;
    return '$base.u3preset.json';
  }

  /// Encodes [preset] and any referenced local images (logo, QR, cover)
  /// into a self-contained UTF-8 JSON bundle.
  static Future<Uint8List> encodePresetBundle(
    NamedFormattingPreset preset,
  ) async {
    final fmt = preset.formatting;
    final embeddedAssets = <String, Map<String, String>>{};

    Future<void> tryEmbed(String key, String filePath) async {
      final trimmed = filePath.trim();
      if (trimmed.isEmpty) return;
      final file = File(trimmed);
      if (!file.existsSync()) return;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return;
      var ext = p.extension(trimmed).replaceFirst('.', '').toLowerCase();
      if (ext.isEmpty || !RegExp(r'^[a-z0-9]{2,5}$').hasMatch(ext)) {
        ext = 'png';
      }
      embeddedAssets[key] = {
        'ext': ext,
        'base64': base64Encode(bytes),
      };
    }

    await tryEmbed('customLogo', fmt.customLogoPath);
    await tryEmbed('footerQrImage', fmt.footerQrImagePath);
    await tryEmbed('coverImage', fmt.coverImagePath);

    final payload = <String, dynamic>{
      'format': bundleFormatId,
      'schemaVersion': currentSchemaVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'preset': preset.toJson(),
      'embeddedAssets': embeddedAssets,
    };

    const encoder = JsonEncoder.withIndent('  ');
    return Uint8List.fromList(utf8.encode(encoder.convert(payload)));
  }

  /// Decodes a `.u3preset.json` bundle and restores any embedded images
  /// into [assetsTargetDir], returning a ready-to-use [NamedFormattingPreset].
  static Future<NamedFormattingPreset> decodePresetBundle(
    Uint8List bytes, {
    required Directory assetsTargetDir,
  }) async {
    final rawText = utf8.decode(bytes);
    final decoded = jsonDecode(rawText);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid preset file structure.');
    }

    if (decoded['format'] != bundleFormatId ||
        decoded['preset'] is! Map<String, dynamic>) {
      throw const FormatException(
        'Not a valid U3 Degitizer formatting preset file.',
      );
    }

    final basePreset = NamedFormattingPreset.fromJson(
      decoded['preset'] as Map<String, dynamic>,
    );
    var fmt = basePreset.formatting;
    final embedded = decoded['embeddedAssets'];
    final stamp = DateTime.now().microsecondsSinceEpoch;

    Future<String> restoreAsset(String key, String originalPath) async {
      if (embedded is Map<String, dynamic> &&
          embedded[key] is Map<String, dynamic>) {
        final assetMap = embedded[key] as Map<String, dynamic>;
        final b64 = assetMap['base64'] as String?;
        if (b64 != null && b64.isNotEmpty) {
          final assetBytes = base64Decode(b64);
          var ext = ((assetMap['ext'] as String?) ?? 'png')
              .replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')
              .toLowerCase();
          if (ext.isEmpty) ext = 'png';
          if (!assetsTargetDir.existsSync()) {
            await assetsTargetDir.create(recursive: true);
          }
          final outFile = File(
            p.join(assetsTargetDir.path, 'u3_preset_${key}_$stamp.$ext'),
          );
          await outFile.writeAsBytes(assetBytes, flush: true);
          return outFile.path;
        }
      }
      // If not embedded, keep original path only if it actually exists locally.
      final trimmed = originalPath.trim();
      if (trimmed.isNotEmpty && File(trimmed).existsSync()) {
        return trimmed;
      }
      return '';
    }

    final restoredLogo = await restoreAsset('customLogo', fmt.customLogoPath);
    final restoredQr =
        await restoreAsset('footerQrImage', fmt.footerQrImagePath);
    final restoredCover = await restoreAsset('coverImage', fmt.coverImagePath);

    fmt = fmt.copyWith(
      customLogoPath: restoredLogo,
      footerQrImagePath: restoredQr,
      coverImagePath: restoredCover,
    );

    return basePreset.copyWith(
      id: 'preset_$stamp',
      formatting: fmt,
    );
  }
}

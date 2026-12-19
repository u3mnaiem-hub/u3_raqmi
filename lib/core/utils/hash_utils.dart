import 'dart:typed_data';
import 'package:crypto/crypto.dart';

class HashUtils {
  /// Stable SHA-256 hash for OCR caching by enhanced image content.
  static String sha256Hex(Uint8List bytes) {
    return sha256.convert(bytes).toString();
  }
}

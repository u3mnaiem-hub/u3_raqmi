/// Utilities for Arabic/English script detection and bidi run splitting.
class ScriptRun {
  const ScriptRun({
    required this.text,
    required this.isArabic,
    required this.isRtl,
    required this.languageTag,
  });

  final String text;
  final bool isArabic;
  final bool isRtl;
  final String languageTag; // 'ar-EG' or 'en-US'
}

class BidiUtils {
  static final RegExp _arabicChar = RegExp(
    r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]',
  );
  static final RegExp _latinChar = RegExp(r'[A-Za-z]');
  static final RegExp _arabicIndicDigits = RegExp(r'[\u0660-\u0669]');

  static bool containsArabic(String text) => _arabicChar.hasMatch(text);
  static bool containsLatin(String text) => _latinChar.hasMatch(text);
  static bool containsArabicIndicDigits(String text) =>
      _arabicIndicDigits.hasMatch(text);

  /// Infers paragraph/line direction based on first strong character.
  static String inferDirection(String text, {String fallback = 'rtl'}) {
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      if (_arabicChar.hasMatch(ch)) return 'rtl';
      if (_latinChar.hasMatch(ch)) return 'ltr';
    }
    return fallback;
  }

  /// Splits mixed Arabic/English lines into contiguous script runs so DOCX/PDF
  /// exporters can apply proper complex-script (`w:rtl`, `w:szCs`, `w:lang`)
  /// attributes per run without scrambling visual order.
  static List<ScriptRun> splitByScript(
    String text, {
    String defaultDirection = 'rtl',
    String arabicLocale = 'ar-EG',
  }) {
    if (text.isEmpty) return const [];

    final runs = <ScriptRun>[];
    final buffer = StringBuffer();
    bool? currentIsArabic;

    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      final isAr = _arabicChar.hasMatch(ch);
      final isLat = _latinChar.hasMatch(ch);

      final bool charIsArabic = isAr
          ? true
          : isLat
              ? false
              : (currentIsArabic ?? (defaultDirection == 'rtl'));

      if (currentIsArabic == null) {
        currentIsArabic = charIsArabic;
      } else if (charIsArabic != currentIsArabic) {
        runs.add(
          ScriptRun(
            text: buffer.toString(),
            isArabic: currentIsArabic,
            isRtl: currentIsArabic,
            languageTag: currentIsArabic ? arabicLocale : 'en-US',
          ),
        );
        buffer.clear();
        currentIsArabic = charIsArabic;
      }
      buffer.write(ch);
    }

    if (buffer.isNotEmpty) {
      final isAr = currentIsArabic ?? (defaultDirection == 'rtl');
      runs.add(
        ScriptRun(
          text: buffer.toString(),
          isArabic: isAr,
          isRtl: isAr,
          languageTag: isAr ? arabicLocale : 'en-US',
        ),
      );
    }

    return runs;
  }
}

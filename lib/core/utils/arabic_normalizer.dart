/// Arabic-aware text normalization for library search and evaluation metrics
/// (Section 8 & Section 10).
class ArabicNormalizer {
  static final RegExp _tashkeel = RegExp(r'[\u064B-\u065F\u0670]');
  static const String _tatweel = '\u0640';

  static const Map<String, String> _arabicIndicDigits = {
    '٠': '0',
    '١': '1',
    '٢': '2',
    '٣': '3',
    '٤': '4',
    '٥': '5',
    '٦': '6',
    '٧': '7',
    '٨': '8',
    '٩': '9',
    '۰': '0',
    '۱': '1',
    '۲': '2',
    '۳': '3',
    '۴': '4',
    '۵': '5',
    '۶': '6',
    '۷': '7',
    '۸': '8',
    '۹': '9',
  };

  /// Normalizes Arabic & English text for tolerant search:
  /// - removes tashkeel (diacritics) and tatweel
  /// - unifies alef/hamza variants (أ إ آ ٱ -> ا)
  /// - unifies alef maqsura / yaa (ى -> ي)
  /// - unifies taa marbuta / haa (ة -> ه)
  /// - normalizes Arabic-Indic digits (٠-٩) to Western digits (0-9)
  static String normalizeForSearch(
    String input, {
    bool ignoreTashkeel = true,
    bool unifyAlef = true,
    bool unifyYaa = true,
    bool unifyTaaMarbuta = true,
    bool unifyDigits = true,
  }) {
    var out = input;
    if (ignoreTashkeel) {
      out = out.replaceAll(_tashkeel, '').replaceAll(_tatweel, '');
    }
    if (unifyAlef) {
      out = out.replaceAll(RegExp(r'[أإآٱ]'), 'ا');
    }
    if (unifyYaa) {
      out = out.replaceAll('ى', 'ي');
    }
    if (unifyTaaMarbuta) {
      out = out.replaceAll('ة', 'ه');
    }
    if (unifyDigits) {
      _arabicIndicDigits.forEach((ar, en) {
        out = out.replaceAll(ar, en);
      });
    }
    return out.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
  }

  /// Returns true when [haystack] contains [query] under Arabic-aware normalization.
  static bool containsArabicAware(String haystack, String query) {
    final normQuery = normalizeForSearch(query);
    if (normQuery.isEmpty) return true;
    return normalizeForSearch(haystack).contains(normQuery);
  }
}

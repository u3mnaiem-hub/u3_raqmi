import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../features/export/domain/export_options.dart';

/// Persists all non-secret user preferences (language, theme, formatting,
/// fast mode, privacy consent, daily OCR page counter) locally as JSON so
/// every setting survives app restarts cleanly.
class AppPreferencesData {
  const AppPreferencesData({
    this.languageCode = 'ar',
    this.themeMode = ThemeMode.light,
    this.fastMode = false,
    this.highAccuracyMode = false,
    this.preserveLineBreaks = true,
    this.cloudConsentAccepted = false,
    this.seenGeminiSetupPrompt = false,
    this.usageDateKey = '',
    this.dailyPagesProcessed = 0,
    this.formatting = const ExportFormattingOptions(),
    this.favoriteFormatting,
  });

  final String languageCode;
  final ThemeMode themeMode;
  final bool fastMode;
  final bool highAccuracyMode;
  final bool preserveLineBreaks;
  final bool cloudConsentAccepted;
  final bool seenGeminiSetupPrompt;
  final String usageDateKey;
  final int dailyPagesProcessed;
  final ExportFormattingOptions formatting;
  final ExportFormattingOptions? favoriteFormatting;

  static String todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  int get effectiveTodayCount =>
      usageDateKey == todayKey() ? dailyPagesProcessed : 0;

  AppPreferencesData copyWith({
    String? languageCode,
    ThemeMode? themeMode,
    bool? fastMode,
    bool? highAccuracyMode,
    bool? preserveLineBreaks,
    bool? cloudConsentAccepted,
    bool? seenGeminiSetupPrompt,
    String? usageDateKey,
    int? dailyPagesProcessed,
    ExportFormattingOptions? formatting,
    ExportFormattingOptions? favoriteFormatting,
  }) {
    return AppPreferencesData(
      languageCode: languageCode ?? this.languageCode,
      themeMode: themeMode ?? this.themeMode,
      fastMode: fastMode ?? this.fastMode,
      highAccuracyMode: highAccuracyMode ?? this.highAccuracyMode,
      preserveLineBreaks: preserveLineBreaks ?? this.preserveLineBreaks,
      cloudConsentAccepted: cloudConsentAccepted ?? this.cloudConsentAccepted,
      seenGeminiSetupPrompt:
          seenGeminiSetupPrompt ?? this.seenGeminiSetupPrompt,
      usageDateKey: usageDateKey ?? this.usageDateKey,
      dailyPagesProcessed: dailyPagesProcessed ?? this.dailyPagesProcessed,
      formatting: formatting ?? this.formatting,
      favoriteFormatting: favoriteFormatting ?? this.favoriteFormatting,
    );
  }

  Map<String, dynamic> toJson() => {
        'languageCode': languageCode,
        'themeMode': themeMode.name,
        'fastMode': fastMode,
        'highAccuracyMode': highAccuracyMode,
        'preserveLineBreaks': preserveLineBreaks,
        'cloudConsentAccepted': cloudConsentAccepted,
        'seenGeminiSetupPrompt': seenGeminiSetupPrompt,
        'usageDateKey': usageDateKey,
        'dailyPagesProcessed': dailyPagesProcessed,
        'formatting': formatting.toJson(),
        if (favoriteFormatting != null)
          'favoriteFormatting': favoriteFormatting!.toJson(),
      };

  factory AppPreferencesData.fromJson(Map<String, dynamic> json) {
    return AppPreferencesData(
      languageCode: (json['languageCode'] as String?) ?? 'ar',
      themeMode: ThemeMode.values.firstWhere(
        (e) => e.name == json['themeMode'],
        orElse: () => ThemeMode.light,
      ),
      fastMode: json['fastMode'] == true,
      highAccuracyMode: json['highAccuracyMode'] == true,
      preserveLineBreaks: json['preserveLineBreaks'] != false,
      cloudConsentAccepted: json['cloudConsentAccepted'] == true,
      seenGeminiSetupPrompt: json['seenGeminiSetupPrompt'] == true,
      usageDateKey: (json['usageDateKey'] as String?) ?? '',
      dailyPagesProcessed: (json['dailyPagesProcessed'] as int?) ?? 0,
      formatting: json['formatting'] is Map<String, dynamic>
          ? ExportFormattingOptions.fromJson(
              json['formatting'] as Map<String, dynamic>,
            )
          : const ExportFormattingOptions(),
      favoriteFormatting: json['favoriteFormatting'] is Map<String, dynamic>
          ? ExportFormattingOptions.fromJson(
              json['favoriteFormatting'] as Map<String, dynamic>,
            )
          : null,
    );
  }
}

class AppPreferencesStorage {
  Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/u3_ocr_preferences.json');
  }

  Future<AppPreferencesData> load() async {
    try {
      final f = await _file();
      if (!f.existsSync()) return const AppPreferencesData();
      final decoded = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      return AppPreferencesData.fromJson(decoded);
    } catch (_) {
      return const AppPreferencesData();
    }
  }

  Future<void> save(AppPreferencesData data) async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode(data.toJson()), flush: true);
    } catch (_) {}
  }
}

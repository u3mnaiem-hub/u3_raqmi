import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:u3_raqmi/core/storage/app_preferences.dart';
import 'package:u3_raqmi/features/export/data/preset_io_service.dart';
import 'package:u3_raqmi/features/export/domain/export_options.dart';

void main() {
  test('PresetIoService exports and restores named preset with embedded assets',
      () async {
    final tempRoot = await Directory.systemTemp.createTemp('u3_preset_test_');
    try {
      final srcDir = Directory('${tempRoot.path}/src')..createSync();
      final dstDir = Directory('${tempRoot.path}/dst')..createSync();

      final logoFile = File('${srcDir.path}/logo.png')
        ..writeAsBytesSync([137, 80, 78, 71, 1, 2, 3, 4]);
      final qrFile = File('${srcDir.path}/qr.png')
        ..writeAsBytesSync([137, 80, 78, 71, 5, 6, 7, 8]);
      final coverFile = File('${srcDir.path}/cover.jpg')
        ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0, 9, 10]);

      final original = NamedFormattingPreset(
        id: 'p1',
        name: 'مذكرة عربي - غلاف أزرق',
        createdAtIso: '2026-12-22T12:00:00.000Z',
        formatting: ExportFormattingOptions(
          paperSize: PaperSizeOption.a4,
          arabicFontFamily: 'Cairo',
          headerMode: PageHeaderMode.allPages,
          headerRightText: 'أكاديمية النخبة',
          customLogoPath: logoFile.path,
          customLogoPlacement: CustomLogoPlacement.topCenter,
          headerLogoSizeMm: 26.0,
          allowHeaderLogoOverflow: true,
          footerQrImagePath: qrFile.path,
          footerQrAlignment: HorizontalSlot.right,
          footerQrSizeMm: 20.0,
          allowFooterQrOverflow: true,
          includeCoverPage: true,
          coverImagePath: coverFile.path,
          coverImageFullPage: true,
          coverTitle: 'مذكرة المراجعة',
        ),
      );

      final bundleBytes = await PresetIoService.encodePresetBundle(original);
      expect(bundleBytes, isNotEmpty);

      // Simulate installing a new app version where original source files no longer exist.
      srcDir.deleteSync(recursive: true);

      final restored = await PresetIoService.decodePresetBundle(
        bundleBytes,
        assetsTargetDir: dstDir,
      );

      expect(restored.name, original.name);
      expect(restored.formatting.arabicFontFamily, 'Cairo');
      expect(restored.formatting.headerRightText, 'أكاديمية النخبة');
      expect(restored.formatting.headerLogoSizeMm, 26.0);
      expect(restored.formatting.footerQrSizeMm, 20.0);
      expect(restored.formatting.coverImageFullPage, isTrue);
      expect(restored.formatting.coverTitle, 'مذكرة المراجعة');

      // All three embedded images must be restored to dstDir with identical bytes.
      expect(File(restored.formatting.customLogoPath).existsSync(), isTrue);
      expect(
        File(restored.formatting.customLogoPath).readAsBytesSync(),
        [137, 80, 78, 71, 1, 2, 3, 4],
      );
      expect(File(restored.formatting.footerQrImagePath).existsSync(), isTrue);
      expect(
        File(restored.formatting.footerQrImagePath).readAsBytesSync(),
        [137, 80, 78, 71, 5, 6, 7, 8],
      );
      expect(File(restored.formatting.coverImagePath).existsSync(), isTrue);
      expect(
        File(restored.formatting.coverImagePath).readAsBytesSync(),
        [0xFF, 0xD8, 0xFF, 0xE0, 9, 10],
      );
    } finally {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    }
  });

  test('PresetIoService rejects invalid JSON bundle', () async {
    final tempDir = await Directory.systemTemp.createTemp('u3_preset_bad_');
    try {
      final badBytes = Uint8List.fromList(utf8.encode('{"foo":"bar"}'));
      expect(
        () => PresetIoService.decodePresetBundle(
          badBytes,
          assetsTargetDir: tempDir,
        ),
        throwsA(isA<FormatException>()),
      );
    } finally {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    }
  });

  test('AppPreferencesData migrates legacy single favoriteFormatting', () {
    final json = <String, dynamic>{
      'languageCode': 'ar',
      'favoriteFormatting': const ExportFormattingOptions(
        arabicFontFamily: 'Amiri',
        headerRightText: 'قديم',
      ).toJson(),
    };

    final prefs = AppPreferencesData.fromJson(json);
    expect(prefs.favoritePresets.length, 1);
    expect(prefs.favoritePresets.first.name, 'التنسيق المفضل');
    expect(prefs.favoritePresets.first.formatting.arabicFontFamily, 'Amiri');
  });

  test('PresetIoService.buildSafeFileName sanitizes illegal characters', () {
    expect(
      PresetIoService.buildSafeFileName('مذكرة: عربي / 2026'),
      'مذكرة_عربي_2026.u3preset.json',
    );
    expect(
      PresetIoService.buildSafeFileName('   '),
      'u3_preset.u3preset.json',
    );
  });
}

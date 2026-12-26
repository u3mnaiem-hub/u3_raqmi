import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/storage/app_preferences.dart';
import '../../documents/data/database/app_database.dart';
import '../../documents/domain/models/document_models.dart';
import '../../documents/domain/models/layout_models.dart';

class BackupRestoreResult {
  const BackupRestoreResult({
    required this.restoredDocuments,
    required this.restoredPages,
    required this.restoredPreferences,
  });

  final int restoredDocuments;
  final int restoredPages;
  final AppPreferencesData? restoredPreferences;
}

/// Creates and restores a complete `.zip` backup of the app:
/// - All formatting options & favorite presets (`preferences.json`)
/// - Curriculum library references (`curriculum_library.json`, if present)
/// - Full history of converted/created documents & pages (`documents.json`)
/// - Referenced asset images (logo, QR image, cover image)
class FullBackupService {
  Future<File> createBackupZip({
    required AppDatabase database,
    required AppPreferencesData preferences,
  }) async {
    final archive = Archive();

    void addJsonFile(String name, Object data) {
      final bytes = utf8.encode(jsonEncode(data));
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    // 1. Preferences & formatting presets
    addJsonFile('preferences.json', preferences.toJson());

    // 2. Curriculum library (if present)
    final docsDir = await getApplicationDocumentsDirectory();
    final currFile = File('${docsDir.path}/curriculum_library.json');
    if (currFile.existsSync()) {
      final currBytes = await currFile.readAsBytes();
      archive.addFile(
        ArchiveFile('curriculum_library.json', currBytes.length, currBytes),
      );
    }

    // 3. All converted & created documents + pages + full layout JSON
    final docs = await database.listDocumentsWithSummary();
    final serializedDocs = <Map<String, dynamic>>[];
    for (final doc in docs) {
      final pages = await database.getPagesForDocument(doc.id);
      serializedDocs.add({
        'id': doc.id,
        'title': doc.title,
        'createdAt': doc.createdAt.toIso8601String(),
        'updatedAt': doc.updatedAt.toIso8601String(),
        'pageCount': doc.pageCount,
        'thumbnailPath': doc.thumbnailPath,
        'documentType': doc.documentType.name,
        'expectedLanguages': doc.expectedLanguages,
        'pages': pages
            .map(
              (p) => {
                'id': p.id,
                'documentId': p.documentId,
                'pageIndex': p.pageIndex,
                'originalImagePath': p.originalImagePath,
                'enhancedImagePath': p.enhancedImagePath,
                'enhancedImageHash': p.enhancedImageHash,
                'overallConfidence': p.overallConfidence,
                'layout': p.layout?.toJson(),
              },
            )
            .toList(),
      });
    }
    addJsonFile('documents.json', {
      'version': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'documents': serializedDocs,
    });

    // 4. Optional formatting assets (logo, QR image, cover image)
    final fmt = preferences.formatting;
    final assetPaths = <String, String>{
      'logo': fmt.customLogoPath,
      'qr': fmt.footerQrImagePath,
      'cover': fmt.coverImagePath,
    };
    final assetManifest = <String, String>{};
    for (final entry in assetPaths.entries) {
      final p = entry.value.trim();
      if (p.isEmpty || !File(p).existsSync()) continue;
      final ext = p.contains('.') ? p.split('.').last.toLowerCase() : 'png';
      final archiveName = 'assets/${entry.key}.$ext';
      final bytes = await File(p).readAsBytes();
      archive.addFile(ArchiveFile(archiveName, bytes.length, bytes));
      assetManifest[entry.key] = archiveName;
    }
    if (assetManifest.isNotEmpty) {
      addJsonFile('asset_manifest.json', assetManifest);
    }

    final zipBytes = ZipEncoder().encode(archive);
    if (zipBytes == null) {
      throw StateError('تعذر ضغط ملف النسخة الاحتياطية.');
    }

    final outFile = File(
      '${docsDir.path}/nova_degitizer_backup_${DateTime.now().millisecondsSinceEpoch}.zip',
    );
    await outFile.writeAsBytes(zipBytes, flush: true);
    return outFile;
  }

  Future<BackupRestoreResult> restoreFromZipBytes({
    required Uint8List zipBytes,
    required AppDatabase database,
  }) async {
    final archive = ZipDecoder().decodeBytes(zipBytes);
    final docsDir = await getApplicationDocumentsDirectory();

    ArchiveFile? findFile(String name) {
      for (final f in archive.files) {
        if (f.isFile && f.name == name) return f;
      }
      return null;
    }

    // 1. Restore optional formatting assets
    final restoredAssets = <String, String>{};
    final manifestFile = findFile('asset_manifest.json');
    if (manifestFile != null) {
      final manifest = jsonDecode(
        utf8.decode(manifestFile.content as List<int>),
      ) as Map<String, dynamic>;
      final assetsDir = Directory('${docsDir.path}/restored_assets');
      if (!assetsDir.existsSync()) {
        await assetsDir.create(recursive: true);
      }
      for (final entry in manifest.entries) {
        final af = findFile(entry.value.toString());
        if (af == null) continue;
        final fileName = entry.value.toString().split('/').last;
        final outAsset = File('${assetsDir.path}/$fileName');
        await outAsset.writeAsBytes(af.content as List<int>, flush: true);
        restoredAssets[entry.key] = outAsset.path;
      }
    }

    // 2. Restore preferences & formatting
    AppPreferencesData? restoredPrefs;
    final prefsFile = findFile('preferences.json');
    if (prefsFile != null) {
      final rawMap = jsonDecode(
        utf8.decode(prefsFile.content as List<int>),
      ) as Map<String, dynamic>;
      var prefs = AppPreferencesData.fromJson(rawMap);
      var fmt = prefs.formatting;
      if (restoredAssets.containsKey('logo')) {
        fmt = fmt.copyWith(customLogoPath: restoredAssets['logo']);
      }
      if (restoredAssets.containsKey('qr')) {
        fmt = fmt.copyWith(footerQrImagePath: restoredAssets['qr']);
      }
      if (restoredAssets.containsKey('cover')) {
        fmt = fmt.copyWith(coverImagePath: restoredAssets['cover']);
      }
      restoredPrefs = prefs.copyWith(formatting: fmt);
    }

    // 3. Restore curriculum library
    final currArchive = findFile('curriculum_library.json');
    if (currArchive != null) {
      final currOut = File('${docsDir.path}/curriculum_library.json');
      await currOut.writeAsBytes(
        currArchive.content as List<int>,
        flush: true,
      );
    }

    // 4. Restore documents & pages history
    int restoredDocs = 0;
    int restoredPages = 0;
    final docsArchive = findFile('documents.json');
    if (docsArchive != null) {
      final docData = jsonDecode(
        utf8.decode(docsArchive.content as List<int>),
      ) as Map<String, dynamic>;
      final docList = (docData['documents'] as List<dynamic>?) ?? const [];
      for (final rawDoc in docList) {
        if (rawDoc is! Map<String, dynamic>) continue;
        final docId = rawDoc['id']?.toString() ?? '';
        if (docId.isEmpty) continue;
        final rawPages = (rawDoc['pages'] as List<dynamic>?) ?? const [];
        final docRecord = DocumentRecord(
          id: docId,
          title: rawDoc['title']?.toString() ?? 'مستند',
          createdAt: DateTime.tryParse(rawDoc['createdAt']?.toString() ?? '') ??
              DateTime.now(),
          updatedAt: DateTime.tryParse(rawDoc['updatedAt']?.toString() ?? '') ??
              DateTime.now(),
          pageCount: (rawDoc['pageCount'] as num?)?.toInt() ?? rawPages.length,
          thumbnailPath: rawDoc['thumbnailPath']?.toString(),
          documentType: DocumentTypeHint.values.firstWhere(
            (e) => e.name == rawDoc['documentType'],
            orElse: () => DocumentTypeHint.mixed,
          ),
          expectedLanguages: (rawDoc['expectedLanguages'] as List<dynamic>?)
                  ?.map((e) => e.toString())
                  .toList() ??
              const ['ar', 'en'],
        );
        await database.saveDocument(docRecord);
        restoredDocs++;

        for (final rawPage in rawPages) {
          if (rawPage is! Map<String, dynamic>) continue;
          final pageId = rawPage['id']?.toString() ?? '';
          if (pageId.isEmpty) continue;
          final layoutJson = rawPage['layout'];
          final layout = layoutJson is Map<String, dynamic>
              ? PageLayout.fromJson(layoutJson)
              : null;
          await database.savePage(
            DocumentPageRecord(
              id: pageId,
              documentId: docId,
              pageIndex: (rawPage['pageIndex'] as num?)?.toInt() ?? 0,
              originalImagePath:
                  rawPage['originalImagePath']?.toString() ?? '',
              enhancedImagePath: rawPage['enhancedImagePath']?.toString(),
              enhancedImageHash: rawPage['enhancedImageHash']?.toString(),
              layout: layout,
              overallConfidence:
                  (rawPage['overallConfidence'] as num?)?.toDouble() ?? 0.0,
            ),
          );
          restoredPages++;
        }
      }
    }

    return BackupRestoreResult(
      restoredDocuments: restoredDocs,
      restoredPages: restoredPages,
      restoredPreferences: restoredPrefs,
    );
  }
}

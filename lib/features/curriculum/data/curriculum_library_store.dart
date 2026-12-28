import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class CurriculumItem {
  const CurriculumItem({
    required this.id,
    required this.title,
    required this.category,
    required this.filePath,
    required this.sizeBytes,
    required this.addedAt,
    this.isAppCopy = false,
    this.geminiFileUri,
    this.geminiFileExpiresAt,
  });

  final String id;
  final String title;
  final String category;
  final String filePath;
  final int sizeBytes;
  final DateTime addedAt;
  final bool isAppCopy;
  final String? geminiFileUri;
  final DateTime? geminiFileExpiresAt;

  bool get exists => filePath.isNotEmpty && File(filePath).existsSync();

  String get formattedSize => formatFileSize(sizeBytes);

  /// True when a cached Gemini Files API URI is still valid with a 5-minute buffer.
  bool hasValidGeminiFileUri([DateTime? now]) {
    final uri = geminiFileUri?.trim() ?? '';
    final exp = geminiFileExpiresAt;
    if (uri.isEmpty || exp == null) return false;
    final refNow = now ?? DateTime.now().toUtc();
    return exp.toUtc().isAfter(refNow.add(const Duration(minutes: 5)));
  }

  CurriculumItem copyWith({
    String? id,
    String? title,
    String? category,
    String? filePath,
    int? sizeBytes,
    DateTime? addedAt,
    bool? isAppCopy,
    String? geminiFileUri,
    DateTime? geminiFileExpiresAt,
    bool clearGeminiFileCache = false,
  }) {
    return CurriculumItem(
      id: id ?? this.id,
      title: title ?? this.title,
      category: category ?? this.category,
      filePath: filePath ?? this.filePath,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      addedAt: addedAt ?? this.addedAt,
      isAppCopy: isAppCopy ?? this.isAppCopy,
      geminiFileUri:
          clearGeminiFileCache ? null : (geminiFileUri ?? this.geminiFileUri),
      geminiFileExpiresAt: clearGeminiFileCache
          ? null
          : (geminiFileExpiresAt ?? this.geminiFileExpiresAt),
    );
  }

  static String formatFileSize(int bytes) {
    if (bytes <= 0) return '0 KB';
    final kb = bytes / 1024.0;
    if (kb < 1024) return '${kb.toStringAsFixed(0)} KB';
    final mb = kb / 1024.0;
    return '${mb.toStringAsFixed(1)} MB';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'category': category,
        'filePath': filePath,
        'sizeBytes': sizeBytes,
        'addedAt': addedAt.toIso8601String(),
        'isAppCopy': isAppCopy,
        if (geminiFileUri != null && geminiFileUri!.isNotEmpty)
          'geminiFileUri': geminiFileUri,
        if (geminiFileExpiresAt != null)
          'geminiFileExpiresAt': geminiFileExpiresAt!.toUtc().toIso8601String(),
      };

  factory CurriculumItem.fromJson(Map<String, dynamic> json) {
    final expRaw = json['geminiFileExpiresAt']?.toString();
    return CurriculumItem(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'ملف PDF',
      category: json['category']?.toString() ?? 'أخرى',
      filePath: json['filePath']?.toString() ?? '',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      addedAt: DateTime.tryParse(json['addedAt']?.toString() ?? '') ??
          DateTime.now(),
      isAppCopy: json['isAppCopy'] == true,
      geminiFileUri: json['geminiFileUri']?.toString(),
      geminiFileExpiresAt:
          expRaw != null && expRaw.isNotEmpty ? DateTime.tryParse(expRaw) : null,
    );
  }
}

/// Persists curriculum PDF references locally as JSON so the app stays small
/// and users can add, categorize, or remove files at any time.
class CurriculumLibraryStore {
  /// Large single PDFs (e.g. 35 MB per grade) are uploaded via Gemini Files API.
  static const int maxSingleFileBytes = 100 * 1024 * 1024; // 100 MB
  static const int maxTotalBatchBytes = 200 * 1024 * 1024; // 200 MB
  /// Threshold below which a small single PDF can be sent inline as base64.
  static const int inlineThresholdBytes = 10 * 1024 * 1024; // 10 MB

  static const List<String> categories = [
    'الصف الرابع',
    'الصف الخامس',
    'الصف السادس',
    'أخرى',
  ];

  Future<File> _storeFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/curriculum_library.json');
  }

  Future<List<CurriculumItem>> loadAll() async {
    try {
      final f = await _storeFile();
      if (!f.existsSync()) return const [];
      final raw = await f.readAsString();
      if (raw.trim().isEmpty) return const [];
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(CurriculumItem.fromJson)
          .where((e) => e.id.isNotEmpty)
          .toList()
        ..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveAll(List<CurriculumItem> items) async {
    final f = await _storeFile();
    final jsonStr = jsonEncode(items.map((e) => e.toJson()).toList());
    await f.writeAsString(jsonStr, flush: true);
  }

  Future<List<CurriculumItem>> addItem(CurriculumItem item) async {
    final current = List<CurriculumItem>.from(await loadAll());
    current.insert(0, item);
    await saveAll(current);
    return current;
  }

  Future<void> updateGeminiFileCache(
    String id, {
    required String fileUri,
    required DateTime expiresAt,
  }) async {
    final current = List<CurriculumItem>.from(await loadAll());
    final idx = current.indexWhere((e) => e.id == id);
    if (idx == -1) return;
    current[idx] = current[idx].copyWith(
      geminiFileUri: fileUri,
      geminiFileExpiresAt: expiresAt.toUtc(),
    );
    await saveAll(current);
  }

  Future<List<CurriculumItem>> deleteItem(String id) async {
    final current = List<CurriculumItem>.from(await loadAll());
    final idx = current.indexWhere((e) => e.id == id);
    if (idx != -1) {
      final item = current.removeAt(idx);
      if (item.isAppCopy && item.exists) {
        try {
          await File(item.filePath).delete();
        } catch (_) {}
      }
      await saveAll(current);
    }
    return current;
  }
}

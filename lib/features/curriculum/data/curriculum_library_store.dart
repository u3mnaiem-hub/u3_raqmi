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
  });

  final String id;
  final String title;
  final String category;
  final String filePath;
  final int sizeBytes;
  final DateTime addedAt;
  final bool isAppCopy;

  bool get exists => filePath.isNotEmpty && File(filePath).existsSync();

  String get formattedSize => formatFileSize(sizeBytes);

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
      };

  factory CurriculumItem.fromJson(Map<String, dynamic> json) {
    return CurriculumItem(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'ملف PDF',
      category: json['category']?.toString() ?? 'أخرى',
      filePath: json['filePath']?.toString() ?? '',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      addedAt: DateTime.tryParse(json['addedAt']?.toString() ?? '') ??
          DateTime.now(),
      isAppCopy: json['isAppCopy'] == true,
    );
  }
}

/// Persists curriculum PDF references locally as JSON so the app stays small
/// and users can add, categorize, or remove files at any time.
class CurriculumLibraryStore {
  static const int maxSingleFileBytes = 15 * 1024 * 1024; // 15 MB
  static const int maxTotalBatchBytes = 18 * 1024 * 1024; // 18 MB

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

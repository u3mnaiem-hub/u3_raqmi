import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/utils/arabic_normalizer.dart';
import '../../domain/models/document_models.dart';
import '../../domain/models/layout_models.dart';

part 'app_database.g.dart';

class DocumentsTable extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get documentType => text().withDefault(const Constant('mixed'))();
  TextColumn get expectedLanguagesJson =>
      text().withDefault(const Constant('["ar","en"]'))();

  @override
  Set<Column> get primaryKey => {id};
}

class PagesTable extends Table {
  TextColumn get id => text()();
  TextColumn get documentId =>
      text().references(DocumentsTable, #id, onDelete: KeyAction.cascade)();
  IntColumn get pageIndex => integer()();
  TextColumn get originalImagePath => text()();
  TextColumn get enhancedImagePath => text().nullable()();
  TextColumn get enhancedImageHash => text().nullable()();
  TextColumn get layoutJson => text().nullable()();
  RealColumn get overallConfidence => real().withDefault(const Constant(0.0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Stores user corrections for the personal dictionary & evaluation set.
class CorrectionsTable extends Table {
  TextColumn get id => text()();
  TextColumn get originalText => text()();
  TextColumn get correctedText => text()();
  TextColumn get contextSnippet => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Caches OCR results keyed by SHA-256 hash of the enhanced image.
class OcrCacheTable extends Table {
  TextColumn get imageHash => text()();
  TextColumn get engine => text()();
  TextColumn get layoutJson => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {imageHash, engine};
}

@DriftDatabase(
  tables: [DocumentsTable, PagesTable, CorrectionsTable, OcrCacheTable],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  @override
  int get schemaVersion => 1;

  Future<List<DocumentRecord>> listDocumentsWithSummary() async {
    final docs = await (select(documentsTable)
          ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]))
        .get();

    final results = <DocumentRecord>[];
    for (final d in docs) {
      final pages = await (select(pagesTable)
            ..where((t) => t.documentId.equals(d.id))
            ..orderBy([(t) => OrderingTerm.asc(t.pageIndex)]))
          .get();
      results.add(
        DocumentRecord(
          id: d.id,
          title: d.title,
          createdAt: d.createdAt,
          updatedAt: d.updatedAt,
          pageCount: pages.length,
          thumbnailPath: pages.isEmpty ? null : pages.first.originalImagePath,
          documentType: DocumentTypeHint.values.firstWhere(
            (e) => e.name == d.documentType,
            orElse: () => DocumentTypeHint.mixed,
          ),
          expectedLanguages: (jsonDecode(d.expectedLanguagesJson) as List)
              .map((e) => e.toString())
              .toList(),
        ),
      );
    }
    return results;
  }

  Future<void> saveDocument(DocumentRecord doc) async {
    await into(documentsTable).insertOnConflictUpdate(
      DocumentsTableCompanion.insert(
        id: doc.id,
        title: doc.title,
        createdAt: doc.createdAt,
        updatedAt: doc.updatedAt,
        documentType: Value(doc.documentType.name),
        expectedLanguagesJson: Value(jsonEncode(doc.expectedLanguages)),
      ),
    );
  }

  Future<void> savePage(DocumentPageRecord page) async {
    await into(pagesTable).insertOnConflictUpdate(
      PagesTableCompanion.insert(
        id: page.id,
        documentId: page.documentId,
        pageIndex: page.pageIndex,
        originalImagePath: page.originalImagePath,
        enhancedImagePath: Value(page.enhancedImagePath),
        enhancedImageHash: Value(page.enhancedImageHash),
        layoutJson:
            Value(page.layout == null ? null : jsonEncode(page.layout!.toJson())),
        overallConfidence: Value(page.overallConfidence),
      ),
    );
  }

  Future<List<DocumentPageRecord>> getPagesForDocument(String docId) async {
    final rows = await (select(pagesTable)
          ..where((t) => t.documentId.equals(docId))
          ..orderBy([(t) => OrderingTerm.asc(t.pageIndex)]))
        .get();
    return rows
        .map(
          (r) => DocumentPageRecord(
            id: r.id,
            documentId: r.documentId,
            pageIndex: r.pageIndex,
            originalImagePath: r.originalImagePath,
            enhancedImagePath: r.enhancedImagePath,
            enhancedImageHash: r.enhancedImageHash,
            layout: r.layoutJson == null
                ? null
                : PageLayout.fromJson(
                    jsonDecode(r.layoutJson!) as Map<String, dynamic>,
                  ),
            overallConfidence: r.overallConfidence,
          ),
        )
        .toList();
  }

  Future<void> deleteDocument(String docId) async {
    await (delete(documentsTable)..where((t) => t.id.equals(docId))).go();
  }

  Future<void> renameDocument(String docId, String newTitle) async {
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty) return;
    await (update(documentsTable)..where((t) => t.id.equals(docId))).write(
      DocumentsTableCompanion(
        title: Value(trimmed),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> duplicateDocument(String docId) async {
    final doc = await (select(documentsTable)
          ..where((t) => t.id.equals(docId)))
        .getSingleOrNull();
    if (doc == null) return;
    final newDocId = const Uuid().v4();
    final now = DateTime.now();
    await into(documentsTable).insert(
      DocumentsTableCompanion.insert(
        id: newDocId,
        title: '${doc.title} (نسخة)',
        createdAt: now,
        updatedAt: now,
        documentType: Value(doc.documentType),
        expectedLanguagesJson: Value(doc.expectedLanguagesJson),
      ),
    );
    final pages = await getPagesForDocument(docId);
    for (final page in pages) {
      await savePage(
        DocumentPageRecord(
          id: const Uuid().v4(),
          documentId: newDocId,
          pageIndex: page.pageIndex,
          originalImagePath: page.originalImagePath,
          enhancedImagePath: page.enhancedImagePath,
          enhancedImageHash: page.enhancedImageHash,
          layout: page.layout,
          overallConfidence: page.overallConfidence,
        ),
      );
    }
  }

  /// Arabic-aware search across titles AND all extracted page texts (Section 8).
  Future<List<DocumentRecord>> searchDocumentsArabicAware(String query) async {
    final allDocs = await listDocumentsWithSummary();
    if (query.trim().isEmpty) return allDocs;

    final matches = <DocumentRecord>[];
    for (final doc in allDocs) {
      if (ArabicNormalizer.containsArabicAware(doc.title, query)) {
        matches.add(doc);
        continue;
      }
      final pages = await getPagesForDocument(doc.id);
      final combinedText = pages
          .expand((p) => p.layout?.blocks ?? const <OcrBlock>[])
          .map((b) => b.plainText())
          .join(' ');
      if (ArabicNormalizer.containsArabicAware(combinedText, query)) {
        matches.add(doc);
      }
    }
    return matches;
  }

  Future<void> recordCorrection(UserCorrectionRecord c) async {
    await into(correctionsTable).insert(
      CorrectionsTableCompanion.insert(
        id: c.id,
        originalText: c.originalText,
        correctedText: c.correctedText,
        contextSnippet: c.contextSnippet,
        createdAt: c.createdAt,
      ),
    );
  }

  Future<List<String>> topDictionaryTerms({int limit = 80}) async {
    final rows = await (select(correctionsTable)
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
          ..limit(300))
        .get();
    final counts = <String, int>{};
    for (final r in rows) {
      final term = r.correctedText.trim();
      if (term.isNotEmpty) {
        counts[term] = (counts[term] ?? 0) + 1;
      }
    }
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted.take(limit).map((e) => e.key).toList();
  }

  Future<PageLayout?> readCachedLayout(String imageHash, String engine) async {
    final row = await (select(ocrCacheTable)
          ..where((t) =>
              t.imageHash.equals(imageHash) & t.engine.equals(engine)))
        .getSingleOrNull();
    if (row == null) return null;
    return PageLayout.fromJson(
      jsonDecode(row.layoutJson) as Map<String, dynamic>,
    );
  }

  Future<void> writeCachedLayout({
    required String imageHash,
    required String engine,
    required PageLayout layout,
  }) async {
    await into(ocrCacheTable).insertOnConflictUpdate(
      OcrCacheTableCompanion.insert(
        imageHash: imageHash,
        engine: engine,
        layoutJson: jsonEncode(layout.toJson()),
        createdAt: DateTime.now(),
      ),
    );
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbFolder.path, 'u3_raqmi.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}

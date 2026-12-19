import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database/app_database.dart';
import '../../domain/models/document_models.dart';

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final documentsListProvider = FutureProvider<List<DocumentRecord>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  return db.listDocumentsWithSummary();
});

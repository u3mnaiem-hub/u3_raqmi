import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../l10n/app_localizations.dart';
import '../domain/models/document_models.dart';
import 'document_providers.dart';

enum _LibrarySort { newest, oldest, title }

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  _LibrarySort _sort = _LibrarySort.newest;
  List<DocumentRecord>? _searchResults;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _runSearch(String val) async {
    setState(() => _query = val);
    if (val.trim().isEmpty) {
      setState(() => _searchResults = null);
      return;
    }
    final db = ref.read(appDatabaseProvider);
    final res = await db.searchDocumentsArabicAware(val);
    if (mounted) setState(() => _searchResults = res);
  }

  List<DocumentRecord> _applySort(List<DocumentRecord> input) {
    final copy = [...input];
    switch (_sort) {
      case _LibrarySort.newest:
        copy.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      case _LibrarySort.oldest:
        copy.sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
      case _LibrarySort.title:
        copy.sort((a, b) => a.title.compareTo(b.title));
    }
    return copy;
  }

  Future<void> _renameDoc(DocumentRecord doc) async {
    final l10n = AppLocalizations.of(context);
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final ctrl = TextEditingController(text: doc.title);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isAr ? 'إعادة تسمية المستند' : 'Rename document'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: Text(l10n.save),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (newName != null && newName.isNotEmpty) {
      await ref.read(appDatabaseProvider).renameDocument(doc.id, newName);
      ref.invalidate(documentsListProvider);
      if (_query.isNotEmpty) await _runSearch(_query);
    }
  }

  Future<void> _duplicateDoc(DocumentRecord doc) async {
    await ref.read(appDatabaseProvider).duplicateDocument(doc.id);
    ref.invalidate(documentsListProvider);
    if (_query.isNotEmpty) await _runSearch(_query);
  }

  Future<void> _deleteDoc(DocumentRecord doc) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.delete),
        content: Text(doc.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(appDatabaseProvider).deleteDocument(doc.id);
      ref.invalidate(documentsListProvider);
      if (_query.isNotEmpty) await _runSearch(_query);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final docsAsync = ref.watch(documentsListProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.appName),
            Text(
              l10n.appSubtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<_LibrarySort>(
            icon: const Icon(Icons.sort),
            onSelected: (v) => setState(() => _sort = v),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: _LibrarySort.newest,
                child: Text(isAr ? 'الأحدث أولاً' : 'Newest first'),
              ),
              PopupMenuItem(
                value: _LibrarySort.oldest,
                child: Text(isAr ? 'الأقدم أولاً' : 'Oldest first'),
              ),
              PopupMenuItem(
                value: _LibrarySort.title,
                child: Text(isAr ? 'حسب الاسم' : 'By title'),
              ),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: l10n.settings,
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              controller: _searchCtrl,
              onChanged: _runSearch,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchCtrl.clear();
                          _runSearch('');
                        },
                      )
                    : null,
                hintText: isAr
                    ? 'بحث ذكي في العناوين والنصوص (يتجاهل التشكيل)…'
                    : 'Arabic-aware search in titles & OCR text…',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                ref.invalidate(documentsListProvider);
                if (_query.isNotEmpty) await _runSearch(_query);
              },
              child: docsAsync.when(
                data: (allDocs) {
                  final docs = _applySort(_searchResults ?? allDocs);
                  if (docs.isEmpty) {
                    return ListView(
                      padding: const EdgeInsets.all(24),
                      children: [
                        const SizedBox(height: 80),
                        Icon(
                          Icons.document_scanner_outlined,
                          size: 72,
                          color: theme.colorScheme.primary.withOpacity(0.6),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _query.isNotEmpty
                              ? (isAr
                                  ? 'لا توجد نتائج مطابقة للبحث.'
                                  : 'No matching documents found.')
                              : l10n.noDocumentsYet,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyLarge,
                        ),
                      ],
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                    itemCount: docs.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (context, index) => _DocumentCard(
                      doc: docs[index],
                      onRename: () => _renameDoc(docs[index]),
                      onDuplicate: () => _duplicateDoc(docs[index]),
                      onDelete: () => _deleteDoc(docs[index]),
                    ),
                  );
                },
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('$e')),
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/capture'),
        icon: const Icon(Icons.camera_alt_outlined),
        label: Text(l10n.scanNewDocument),
      ),
    );
  }
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({
    required this.doc,
    required this.onRename,
    required this.onDuplicate,
    required this.onDelete,
  });

  final DocumentRecord doc;
  final VoidCallback onRename;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final dateFmt =
        DateFormat.yMMMd(Localizations.localeOf(context).languageCode);

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.push('/review/${doc.id}'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 58,
                  height: 76,
                  child: doc.thumbnailPath != null &&
                          File(doc.thumbnailPath!).existsSync()
                      ? Image.file(
                          File(doc.thumbnailPath!),
                          fit: BoxFit.cover,
                        )
                      : Container(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest,
                          child: const Icon(Icons.description_outlined),
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      doc.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${dateFmt.format(doc.updatedAt)} • ${l10n.pagesCount(doc.pageCount)}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'rename') onRename();
                  if (v == 'duplicate') onDuplicate();
                  if (v == 'delete') onDelete();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'rename',
                    child: Text(isAr ? 'إعادة تسمية' : 'Rename'),
                  ),
                  PopupMenuItem(
                    value: 'duplicate',
                    child: Text(isAr ? 'تكرار' : 'Duplicate'),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(l10n.delete),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

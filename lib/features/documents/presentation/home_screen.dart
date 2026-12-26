import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../core/security/secure_key_storage.dart';
import '../../../core/widgets/glass_widgets.dart';
import '../../../l10n/app_localizations.dart';
import '../../ocr/data/gemini_ocr_engine.dart';
import '../../settings/presentation/settings_screen.dart';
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
  bool _checkedFirstRun = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowGeminiPrompt());
  }

  Future<void> _maybeShowGeminiPrompt() async {
    if (_checkedFirstRun) return;
    _checkedFirstRun = true;

    // Wait briefly so persisted preferences hydrate before checking first-run flag
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;

    final prefs = ref.read(appPreferencesProvider);
    if (prefs.seenGeminiSetupPrompt) return;

    final geminiConfigured =
        await GeminiOcrEngine(keyStorage: SecureKeyStorage()).isConfigured();
    if (geminiConfigured || !mounted) return;

    final isAr = prefs.languageCode == 'ar';
    final notifier = ref.read(appPreferencesProvider.notifier);

    final openSettings = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.auto_awesome, size: 36, color: Color(0xFF0EA5E9)),
        title: Text(
          isAr ? 'تفعيل محرك Gemini للـ OCR' : 'Enable Gemini OCR Engine',
        ),
        content: Text(
          isAr
              ? 'مرحباً بك في U3 Degitizer!\nللحصول على أعلى دقة في قراءة العربي وخط اليد وتحويل ملفات PDF أونلاين، يُرجى تفعيل مفتاح Gemini API في الإعدادات (مجاني من Google AI Studio).'
              : 'Welcome to U3 Degitizer!\nFor maximum Arabic/English handwriting accuracy and online PDF conversion, please add your free Gemini API key in Settings.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(isAr ? 'لاحقاً' : 'Later'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.key_outlined),
            label: Text(isAr ? 'تفعيل المفتاح الآن' : 'Configure Key Now'),
          ),
        ],
      ),
    );

    await notifier.update(
      ref.read(appPreferencesProvider).copyWith(seenGeminiSetupPrompt: true),
    );
    if (openSettings == true && mounted) {
      context.push('/settings');
    }
  }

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
    final prefs = ref.watch(appPreferencesProvider);
    final prefsNotifier = ref.read(appPreferencesProvider.notifier);
    final isAr = prefs.languageCode == 'ar';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final docsAsync = ref.watch(documentsListProvider);
    final theme = Theme.of(context);

    return GlassScaffoldBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(
            children: [
              // Top Centered Logo + App Title Glass Header
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                child: GlassContainer(
                  borderRadius: 22,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.asset(
                          'assets/icon/app_icon.png',
                          width: 44,
                          height: 44,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              gradient: const LinearGradient(
                                colors: [Color(0xFF0EA5E9), Color(0xFF0F4C5C)],
                              ),
                            ),
                            alignment: Alignment.center,
                            child: const Text(
                              'U3',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w900,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: isAr
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              child: Text(
                                l10n.appName,
                                maxLines: 1,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: isAr
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              child: Text(
                                l10n.appSubtitle,
                                maxLines: 1,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontSize: 10.5,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Body: Vertical Glass Icon Dock fixed on the physical LEFT + Main Content
              Expanded(
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Vertical Glass Dock on the LEFT side of the screen
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 4, 6, 12),
                        child: GlassContainer(
                          borderRadius: 18,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 10,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              GlassIconButton(
                                tooltip: l10n.settings,
                                onTap: () => context.push('/settings'),
                                child: const Icon(
                                  Icons.settings_outlined,
                                  size: 19,
                                ),
                              ),
                              const SizedBox(height: 10),
                              GlassIconButton(
                                tooltip: isAr
                                    ? 'Switch to English'
                                    : 'التبديل للعربية',
                                onTap: () => prefsNotifier.update(
                                  prefs.copyWith(
                                    languageCode: isAr ? 'en' : 'ar',
                                  ),
                                ),
                                child: Text(
                                  isAr ? 'EN' : 'ع',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              GlassIconButton(
                                tooltip: isDark
                                    ? (isAr ? 'الوضع النهاري' : 'Light mode')
                                    : (isAr ? 'الوضع الليلي' : 'Dark mode'),
                                onTap: () => prefsNotifier.update(
                                  prefs.copyWith(
                                    themeMode: isDark
                                        ? ThemeMode.light
                                        : ThemeMode.dark,
                                  ),
                                ),
                                child: Icon(
                                  isDark
                                      ? Icons.light_mode_rounded
                                      : Icons.dark_mode_rounded,
                                  size: 18,
                                  color: isDark
                                      ? const Color(0xFFFBBF24)
                                      : const Color(0xFF0F4C5C),
                                ),
                              ),
                              const SizedBox(height: 10),
                              GlassIconButton(
                                tooltip: isAr
                                    ? 'دليل الاستخدام والمساعدة'
                                    : 'Help & User Guide',
                                onTap: () => context.push('/help'),
                                child: const Icon(
                                  Icons.help_outline_rounded,
                                  size: 19,
                                  color: Color(0xFF0EA5E9),
                                ),
                              ),
                              const SizedBox(height: 10),
                              GlassIconButton(
                                tooltip: isAr
                                    ? 'مكتبة المناهج'
                                    : 'Curriculum Library',
                                onTap: () => context.push('/curriculum'),
                                child: const Icon(
                                  Icons.menu_book_outlined,
                                  size: 19,
                                  color: Color(0xFF10B981),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // Main Library Area (restores RTL for Arabic / LTR for English)
                      Expanded(
                        child: Directionality(
                          textDirection:
                              isAr ? TextDirection.rtl : TextDirection.ltr,
                          child: Column(
                            children: [
                              // Frosted Glass Search + Sort Row
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(6, 4, 14, 8),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: GlassContainer(
                                        borderRadius: 16,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 2,
                                        ),
                                        child: TextField(
                                          controller: _searchCtrl,
                                          onChanged: _runSearch,
                                          style: const TextStyle(fontSize: 12.5),
                                          decoration: InputDecoration(
                                            border: InputBorder.none,
                                            isDense: true,
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                              vertical: 10,
                                            ),
                                            prefixIcon: const Icon(
                                              Icons.search,
                                              size: 18,
                                            ),
                                            prefixIconConstraints:
                                                const BoxConstraints(
                                              minWidth: 28,
                                              minHeight: 28,
                                            ),
                                            suffixIcon: _query.isNotEmpty
                                                ? IconButton(
                                                    icon: const Icon(
                                                      Icons.clear,
                                                      size: 16,
                                                    ),
                                                    onPressed: () {
                                                      _searchCtrl.clear();
                                                      _runSearch('');
                                                    },
                                                  )
                                                : null,
                                            hintText: isAr
                                                ? 'بحث ذكي في العناوين والنصوص'
                                                : 'Smart search in titles & text',
                                            hintStyle: TextStyle(
                                              fontSize: 11,
                                              color: theme
                                                  .colorScheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    PopupMenuButton<_LibrarySort>(
                                      onSelected: (v) =>
                                          setState(() => _sort = v),
                                      itemBuilder: (_) => [
                                        PopupMenuItem(
                                          value: _LibrarySort.newest,
                                          child: Text(
                                            isAr
                                                ? 'الأحدث أولاً'
                                                : 'Newest first',
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: _LibrarySort.oldest,
                                          child: Text(
                                            isAr
                                                ? 'الأقدم أولاً'
                                                : 'Oldest first',
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: _LibrarySort.title,
                                          child: Text(
                                            isAr ? 'حسب الاسم' : 'By title',
                                          ),
                                        ),
                                      ],
                                      child: GlassContainer(
                                        borderRadius: 14,
                                        padding: const EdgeInsets.all(11),
                                        child: const Icon(Icons.sort, size: 20),
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              // Saved Documents List (Glassmorphic Cards)
                              Expanded(
                                child: RefreshIndicator(
                                  onRefresh: () async {
                                    ref.invalidate(documentsListProvider);
                                    if (_query.isNotEmpty) {
                                      await _runSearch(_query);
                                    }
                                  },
                                  child: docsAsync.when(
                                    data: (allDocs) {
                                      final docs = _applySort(
                                        _searchResults ?? allDocs,
                                      );
                                      if (docs.isEmpty) {
                                        return ListView(
                                          padding: const EdgeInsets.fromLTRB(
                                            8,
                                            24,
                                            14,
                                            24,
                                          ),
                                          children: [
                                            const SizedBox(height: 36),
                                            GlassContainer(
                                              borderRadius: 24,
                                              padding: const EdgeInsets.all(24),
                                              child: Column(
                                                children: [
                                                  Icon(
                                                    Icons
                                                        .document_scanner_outlined,
                                                    size: 60,
                                                    color: theme
                                                        .colorScheme.primary,
                                                  ),
                                                  const SizedBox(height: 14),
                                                  Text(
                                                    _query.isNotEmpty
                                                        ? (isAr
                                                            ? 'لا توجد نتائج مطابقة للبحث.'
                                                            : 'No matching documents found.')
                                                        : l10n.noDocumentsYet,
                                                    textAlign: TextAlign.center,
                                                    style: theme
                                                        .textTheme.bodyLarge,
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        );
                                      }
                                      return ListView.separated(
                                        padding: const EdgeInsets.fromLTRB(
                                          6,
                                          4,
                                          14,
                                          96,
                                        ),
                                        itemCount: docs.length,
                                        separatorBuilder: (_, __) =>
                                            const SizedBox(height: 10),
                                        itemBuilder: (context, index) =>
                                            _DocumentCard(
                                          doc: docs[index],
                                          onRename: () =>
                                              _renameDoc(docs[index]),
                                          onDuplicate: () =>
                                              _duplicateDoc(docs[index]),
                                          onDelete: () =>
                                              _deleteDoc(docs[index]),
                                        ),
                                      );
                                    },
                                    loading: () => const Center(
                                      child: CircularProgressIndicator(),
                                    ),
                                    error: (e, _) => Center(child: Text('$e')),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        floatingActionButton: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            FloatingActionButton.extended(
              heroTag: 'dictate_fab',
              onPressed: () => context.push('/dictate'),
              icon: const Icon(Icons.mic_rounded),
              label: Text(isAr ? 'إملاء صوتي جديد' : 'Voice dictation'),
            ),
            const SizedBox(height: 10),
            FloatingActionButton.extended(
              heroTag: 'scan_fab',
              onPressed: () => context.push('/capture'),
              icon: const Icon(Icons.camera_alt_outlined),
              label: Text(l10n.scanNewDocument),
            ),
          ],
        ),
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

    return GlassContainer(
      borderRadius: 18,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => context.push('/review/${doc.id}'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 54,
                  height: 70,
                  child: doc.thumbnailPath != null &&
                          File(doc.thumbnailPath!).existsSync()
                      ? Image.file(
                          File(doc.thumbnailPath!),
                          fit: BoxFit.cover,
                        )
                      : Container(
                          color: Theme.of(context)
                              .colorScheme
                              .primary
                              .withOpacity(0.16),
                          child: const Icon(Icons.description_outlined),
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: isAr
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Text(
                        doc.title,
                        maxLines: 1,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: isAr
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Text(
                        '${dateFmt.format(doc.updatedAt)} • ${l10n.pagesCount(doc.pageCount)}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontSize: 11,
                              color:
                                  Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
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

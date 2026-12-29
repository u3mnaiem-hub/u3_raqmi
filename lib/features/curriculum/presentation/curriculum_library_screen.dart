import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/security/secure_key_storage.dart';
import '../../../core/widgets/glass_widgets.dart';
import '../../documents/domain/models/document_models.dart';
import '../../documents/domain/models/layout_models.dart';
import '../../documents/presentation/document_providers.dart';
import '../../ocr/data/gemini_ocr_engine.dart';
import '../../settings/presentation/settings_screen.dart';
import '../data/curriculum_library_store.dart';

enum _CurriculumTaskMode { questionBank, summary, custom }

class CurriculumLibraryScreen extends ConsumerStatefulWidget {
  const CurriculumLibraryScreen({super.key});

  @override
  ConsumerState<CurriculumLibraryScreen> createState() =>
      _CurriculumLibraryScreenState();
}

class _CurriculumLibraryScreenState
    extends ConsumerState<CurriculumLibraryScreen> {
  final CurriculumLibraryStore _store = CurriculumLibraryStore();
  final TextEditingController _instructionsCtrl = TextEditingController();

  List<CurriculumItem> _items = const [];
  final Set<String> _selectedIds = {};
  String _selectedCategory = 'الكل';
  _CurriculumTaskMode _taskMode = _CurriculumTaskMode.questionBank;
  bool _shuffleQuestions = true;
  bool _loading = true;
  bool _isProcessing = false;
  String _progressLabel = '';

  @override
  void initState() {
    super.initState();
    _loadItems();
  }

  @override
  void dispose() {
    _instructionsCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadItems() async {
    final loaded = await _store.loadAll();
    if (!mounted) return;
    setState(() {
      _items = loaded;
      _selectedIds.removeWhere((id) => !loaded.any((e) => e.id == id));
      _loading = false;
    });
  }

  List<CurriculumItem> get _filteredItems {
    if (_selectedCategory == 'الكل') return _items;
    return _items.where((e) => e.category == _selectedCategory).toList();
  }

  List<CurriculumItem> get _selectedItems =>
      _items.where((e) => _selectedIds.contains(e.id)).toList();

  int get _selectedTotalBytes =>
      _selectedItems.fold<int>(0, (sum, e) => sum + e.sizeBytes);

  bool get _exceedsBatchLimit =>
      _selectedTotalBytes > CurriculumLibraryStore.maxTotalBatchBytes;

  Future<void> _addPdfFile() async {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: true,
        allowMultiple: false,
      );
      if (result == null || result.files.isEmpty) return;

      final picked = result.files.single;
      final Uint8List? rawBytes = picked.bytes ??
          (picked.path != null && File(picked.path!).existsSync()
              ? await File(picked.path!).readAsBytes()
              : null);

      if (rawBytes == null || rawBytes.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isAr ? 'تعذر قراءة الملف المختار.' : 'Could not read file.',
            ),
          ),
        );
        return;
      }

      final isPdfByName = picked.name.toLowerCase().endsWith('.pdf');
      final isPdfByHeader = rawBytes.length >= 4 &&
          rawBytes[0] == 0x25 &&
          rawBytes[1] == 0x50 &&
          rawBytes[2] == 0x44 &&
          rawBytes[3] == 0x46;

      if (!isPdfByName && !isPdfByHeader) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isAr
                  ? 'الرجاء اختيار ملف بصيغة PDF فقط.'
                  : 'Please select a PDF file only.',
            ),
          ),
        );
        return;
      }

      if (rawBytes.length > CurriculumLibraryStore.maxSingleFileBytes) {
        if (!mounted) return;
        final sizeStr = CurriculumItem.formatFileSize(rawBytes.length);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isAr
                  ? 'حجم الملف ($sizeStr) أكبر من الحد المسموح (100 ميجابايت). راجع صفحة حدود حجم الملفات.'
                  : 'File size ($sizeStr) exceeds the 100 MB limit.',
            ),
            action: SnackBarAction(
              label: isAr ? 'المساعدة' : 'Help',
              onPressed: () => context.push('/curriculum-help'),
            ),
          ),
        );
        return;
      }

      // Ask user for a clean display title and grade category
      final defaultTitle = picked.name.replaceAll(
        RegExp(r'\.pdf$', caseSensitive: false),
        '',
      );
      if (!mounted) return;
      final meta = await _promptFileMetadata(defaultTitle);
      if (meta == null || !mounted) return;

      // Prefer referencing the external path directly so the app stays small.
      String finalPath;
      bool isAppCopy = false;
      if (picked.path != null && File(picked.path!).existsSync()) {
        finalPath = picked.path!;
      } else {
        final docsDir = await getApplicationDocumentsDirectory();
        final refsDir = Directory('${docsDir.path}/curriculum_refs');
        if (!refsDir.existsSync()) {
          await refsDir.create(recursive: true);
        }
        finalPath =
            '${refsDir.path}/ref_${DateTime.now().millisecondsSinceEpoch}.pdf';
        await File(finalPath).writeAsBytes(rawBytes, flush: true);
        isAppCopy = true;
      }

      final newItem = CurriculumItem(
        id: const Uuid().v4(),
        title: meta.$1,
        category: meta.$2,
        filePath: finalPath,
        sizeBytes: rawBytes.length,
        addedAt: DateTime.now(),
        isAppCopy: isAppCopy,
      );

      final updated = await _store.addItem(newItem);
      if (!mounted) return;
      setState(() {
        _items = updated;
        _selectedIds.add(newItem.id);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr ? 'تعذر إضافة الملف: $e' : 'Failed to add file: $e',
          ),
        ),
      );
    }
  }

  Future<(String, String)?> _promptFileMetadata(String defaultTitle) async {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final titleCtrl = TextEditingController(text: defaultTitle);
    String chosenCat = CurriculumLibraryStore.categories.first;

    final result = await showDialog<(String, String)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(
            isAr ? 'إضافة مرجع للمكتبة' : 'Add Reference to Library',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: InputDecoration(
                  labelText: isAr ? 'اسم الملف / الوحدة' : 'File / Unit name',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: chosenCat,
                decoration: InputDecoration(
                  labelText: isAr ? 'التصنيف / الصف' : 'Category / Grade',
                  border: const OutlineInputBorder(),
                ),
                items: CurriculumLibraryStore.categories
                    .map(
                      (c) => DropdownMenuItem<String>(
                        value: c,
                        child: Text(c),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setLocal(() => chosenCat = v);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(isAr ? 'إلغاء' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final t = titleCtrl.text.trim();
                Navigator.of(ctx).pop(
                  (t.isNotEmpty ? t : defaultTitle, chosenCat),
                );
              },
              child: Text(isAr ? 'إضافة' : 'Add'),
            ),
          ],
        ),
      ),
    );
    titleCtrl.dispose();
    return result;
  }

  Future<void> _deleteItem(CurriculumItem item) async {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isAr ? 'حذف المرجع من المكتبة؟' : 'Remove reference?'),
        content: Text(item.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(isAr ? 'إلغاء' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isAr ? 'حذف' : 'Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final updated = await _store.deleteItem(item.id);
    if (!mounted) return;
    setState(() {
      _items = updated;
      _selectedIds.remove(item.id);
    });
  }

  Future<void> _generateDocument() async {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final selected = _selectedItems;
    if (selected.isEmpty || _isProcessing) return;

    if (_exceedsBatchLimit) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr
                ? 'مجموع الملفات المحددة يتجاوز 200 ميجابايت. قلل عدد الملفات أو راجع المساعدة.'
                : 'Selected files exceed the 200 MB limit.',
          ),
          action: SnackBarAction(
            label: isAr ? 'المساعدة' : 'Help',
            onPressed: () => context.push('/curriculum-help'),
          ),
        ),
      );
      return;
    }

    final missing = selected.where((e) => !e.exists).toList();
    if (missing.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr
                ? 'ملف «${missing.first.title}» غير موجود على الجهاز (ربما نُقل أو حُذف).'
                : 'File "${missing.first.title}" is missing from device.',
          ),
        ),
      );
      return;
    }

    final keyStorage = SecureKeyStorage();
    final engine = GeminiOcrEngine(keyStorage: keyStorage);
    if (!await engine.isConfigured()) {
      if (!mounted) return;
      final goSettings = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(
            Icons.key_outlined,
            size: 32,
            color: Color(0xFF0EA5E9),
          ),
          title: Text(
            isAr ? 'مطلوب تفعيل خدمة التحويل' : 'API Key Required',
          ),
          content: Text(
            isAr
                ? 'يرجى إضافة مفتاح التفعيل في الإعدادات أولاً لإنشاء الملخصات وبنوك الأسئلة.'
                : 'Please add your API key in Settings first.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(isAr ? 'إلغاء' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(isAr ? 'فتح الإعدادات' : 'Open Settings'),
            ),
          ],
        ),
      );
      if (goSettings == true && mounted) {
        context.push('/settings');
      }
      return;
    }

    final extra = _instructionsCtrl.text.trim();
    if (_taskMode == _CurriculumTaskMode.custom && extra.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr
                ? 'اكتب المطلوب في خانة التعليمات أولاً.'
                : 'Please enter your instructions first.',
          ),
        ),
      );
      return;
    }

    final taskPrompt = switch (_taskMode) {
      _CurriculumTaskMode.questionBank =>
        'أنشئ بنك أسئلة منظّم ومشروح من الملفات المرفقة يشمل أسئلة متنوعة (اختيار من متعدد، صح وخطأ، أكمل، وأسئلة مقالية قصيرة) ثم أضف صفحة منفصلة لنموذج الإجابة النموذجي.\n${extra.isNotEmpty ? 'توجيهات إضافية من المستخدم: $extra' : ''}',
      _CurriculumTaskMode.summary =>
        'أنشئ ملخصاً دراسياً واضحاً ومنظماً من الملفات المرفقة يشمل العناوين الرئيسية، المفاهيم والتعريفات الأساسية، وأهم النقاط للمراجعة.\n${extra.isNotEmpty ? 'توجيهات إضافية من المستخدم: $extra' : ''}',
      _CurriculumTaskMode.custom => extra,
    };

    setState(() {
      _isProcessing = true;
      _progressLabel = _taskMode == _CurriculumTaskMode.questionBank
          ? (isAr
              ? 'فحص فهرس المنهج بالكامل (الوحدات والدروس)…'
              : 'Scanning full syllabus (units & lessons)…')
          : (isAr
              ? 'تحليل الملفات وإعداد المذكرة…'
              : 'Analyzing files and preparing document…');
    });

    try {
      final pdfInputs = <GeminiPdfInput>[];
      for (final item in selected) {
        final bytes = await File(item.filePath).readAsBytes();
        pdfInputs.add(
          GeminiPdfInput(
            displayName: item.title,
            bytes: bytes,
            cachedFileUri: item.geminiFileUri,
            cachedExpiresAt: item.geminiFileExpiresAt,
            onUploaded: (uploaded) => _store.updateGeminiFileCache(
              item.id,
              fileUri: uploaded.fileUri,
              expiresAt: uploaded.expiresAt,
            ),
          ),
        );
      }

      final layouts = _taskMode == _CurriculumTaskMode.questionBank
          ? await engine.runComprehensiveQuestionBank(
              pdfInputs: pdfInputs,
              expectedLanguages: isAr ? const ['ar', 'en'] : const ['en'],
              extraInstructions: extra,
              shuffleAcrossCurriculum: _shuffleQuestions,
              onStatus: (label) {
                if (mounted) {
                  setState(() => _progressLabel = label);
                }
              },
            )
          : await engine.runMultiPdfTask(
              pdfInputs: pdfInputs,
              taskPrompt: taskPrompt,
              expectedLanguages: isAr ? const ['ar', 'en'] : const ['en'],
              onStatus: (label) {
                if (mounted) {
                  setState(() => _progressLabel = label);
                }
              },
            );

      final db = ref.read(appDatabaseProvider);
      final docId = const Uuid().v4();
      final now = DateTime.now();
      final modeTitle = switch (_taskMode) {
        _CurriculumTaskMode.questionBank =>
          isAr ? 'بنك أسئلة' : 'Question Bank',
        _CurriculumTaskMode.summary => isAr ? 'ملخص' : 'Summary',
        _CurriculumTaskMode.custom => isAr ? 'مذكرة' : 'Study Note',
      };
      final title = selected.length == 1
          ? '$modeTitle - ${selected.first.title}'
          : '$modeTitle (${selected.length} ملفات) ${now.day}/${now.month}';

      await db.saveDocument(
        DocumentRecord(
          id: docId,
          title: title,
          createdAt: now,
          updatedAt: now,
          pageCount: layouts.length,
          documentType: DocumentTypeHint.mixed,
          expectedLanguages: const ['ar', 'en'],
        ),
      );

      for (var i = 0; i < layouts.length; i++) {
        await db.savePage(
          DocumentPageRecord(
            id: const Uuid().v4(),
            documentId: docId,
            pageIndex: i,
            originalImagePath: '',
            enhancedImagePath: null,
            layout: layouts[i],
            overallConfidence: layouts[i].overallConfidence == 0
                ? 0.95
                : layouts[i].overallConfidence,
          ),
        );
      }

      await ref
          .read(appPreferencesProvider.notifier)
          .incrementDailyUsage(layouts.length);
      ref.invalidate(documentsListProvider);

      if (!mounted) return;
      setState(() => _isProcessing = false);
      context.push('/review/$docId');
    } catch (e) {
      if (!mounted) return;
      setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr ? 'تعذر إنشاء المذكرة: $e' : 'Failed to generate note: $e',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final theme = Theme.of(context);
    final filtered = _filteredItems;
    final totalSelected = _selectedTotalBytes;
    final limitBytes = CurriculumLibraryStore.maxTotalBatchBytes;
    final ratio = (totalSelected / limitBytes).clamp(0.0, 1.0);

    return GlassScaffoldBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(isAr ? 'مكتبة المناهج' : 'Curriculum Library'),
          actions: [
            IconButton(
              tooltip: isAr ? 'حدود حجم الملفات' : 'File size limits',
              icon: const Icon(Icons.help_outline_rounded),
              onPressed: () => context.push('/curriculum-help'),
            ),
            IconButton(
              tooltip: isAr ? 'إضافة ملف PDF' : 'Add PDF',
              icon: const Icon(Icons.add_circle_outline_rounded),
              onPressed: _isProcessing ? null : _addPdfFile,
            ),
          ],
        ),
        body: Stack(
          children: [
            Column(
              children: [
                // Size limit status bar
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  color: _exceedsBatchLimit
                      ? Colors.red.withOpacity(0.16)
                      : Colors.teal.withOpacity(0.10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            _exceedsBatchLimit
                                ? Icons.warning_amber_rounded
                                : Icons.inventory_2_outlined,
                            size: 18,
                            color: _exceedsBatchLimit
                                ? Colors.red
                                : theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              isAr
                                  ? 'المحدد: ${_selectedIds.length} ملف — ${CurriculumItem.formatFileSize(totalSelected)} من 200 MB'
                                  : 'Selected: ${_selectedIds.length} — ${CurriculumItem.formatFileSize(totalSelected)} / 200 MB',
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => context.push('/curriculum-help'),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            child: Text(isAr ? 'الحدود' : 'Limits'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                        value: ratio,
                        color: _exceedsBatchLimit ? Colors.red : null,
                      ),
                    ],
                  ),
                ),

                // Grade / category filter chips
                SizedBox(
                  height: 48,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    children: [
                      for (final cat in [
                        'الكل',
                        ...CurriculumLibraryStore.categories,
                      ])
                        Padding(
                          padding: const EdgeInsets.only(left: 6, right: 2),
                          child: ChoiceChip(
                            label: Text(cat),
                            selected: _selectedCategory == cat,
                            onSelected: (_) =>
                                setState(() => _selectedCategory = cat),
                          ),
                        ),
                    ],
                  ),
                ),

                // Files list
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : filtered.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: GlassContainer(
                                  borderRadius: 22,
                                  padding: const EdgeInsets.all(22),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.menu_book_outlined,
                                        size: 56,
                                        color: theme.colorScheme.primary,
                                      ),
                                      const SizedBox(height: 12),
                                      Text(
                                        isAr
                                            ? 'لا توجد ملفات مناهج بعد.\nاضغط «إضافة ملف PDF» لإضافة الكتب أو الوحدات والبدء.'
                                            : 'No curriculum files yet.\nTap "Add PDF" to begin.',
                                        textAlign: TextAlign.center,
                                      ),
                                      const SizedBox(height: 14),
                                      FilledButton.icon(
                                        onPressed: _addPdfFile,
                                        icon: const Icon(
                                          Icons.upload_file_outlined,
                                        ),
                                        label: Text(
                                          isAr ? 'إضافة ملف PDF' : 'Add PDF',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(
                                14,
                                6,
                                14,
                                12,
                              ),
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (ctx, i) {
                                final item = filtered[i];
                                final isSelected =
                                    _selectedIds.contains(item.id);
                                final exists = item.exists;
                                return GlassContainer(
                                  borderRadius: 16,
                                  child: CheckboxListTile(
                                    value: isSelected,
                                    onChanged: (v) {
                                      setState(() {
                                        if (v == true) {
                                          _selectedIds.add(item.id);
                                        } else {
                                          _selectedIds.remove(item.id);
                                        }
                                      });
                                    },
                                    title: Text(
                                      item.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    subtitle: Row(
                                      children: [
                                        Text(
                                          '${item.category} • ${item.formattedSize}',
                                          style: theme.textTheme.bodySmall,
                                        ),
                                        if (!exists) ...[
                                          const SizedBox(width: 8),
                                          const Text(
                                            'ملف مفقود',
                                            style: TextStyle(
                                              color: Colors.red,
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    secondary: IconButton(
                                      tooltip: isAr ? 'حذف' : 'Delete',
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                      ),
                                      onPressed: () => _deleteItem(item),
                                    ),
                                  ),
                                );
                              },
                            ),
                ),

                // Bottom action panel
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                    child: GlassContainer(
                      borderRadius: 20,
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SegmentedButton<_CurriculumTaskMode>(
                            segments: [
                              ButtonSegment(
                                value: _CurriculumTaskMode.questionBank,
                                label: Text(isAr ? 'بنك أسئلة' : 'Questions'),
                              ),
                              ButtonSegment(
                                value: _CurriculumTaskMode.summary,
                                label: Text(isAr ? 'ملخص' : 'Summary'),
                              ),
                              ButtonSegment(
                                value: _CurriculumTaskMode.custom,
                                label: Text(isAr ? 'مخصّص' : 'Custom'),
                              ),
                            ],
                            selected: {_taskMode},
                            onSelectionChanged: (s) =>
                                setState(() => _taskMode = s.first),
                          ),
                          if (_taskMode == _CurriculumTaskMode.questionBank) ...[
                            const SizedBox(height: 6),
                            SwitchListTile.adaptive(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                              value: _shuffleQuestions,
                              onChanged: (v) =>
                                  setState(() => _shuffleQuestions = v),
                              title: Text(
                                isAr
                                    ? 'ترتيب عشوائي شامل لكامل المنهج'
                                    : 'Shuffle across entire curriculum',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                isAr
                                    ? 'خلط أسئلة كل الوحدات داخل كل نوع مع نموذج إجابة موحّد'
                                    : 'Mixes all units inside each question type with one Answer Key',
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          TextField(
                            controller: _instructionsCtrl,
                            maxLines: 2,
                            minLines: 1,
                            decoration: InputDecoration(
                              isDense: true,
                              border: const OutlineInputBorder(),
                              hintText: _taskMode == _CurriculumTaskMode.custom
                                  ? (isAr
                                      ? 'اكتب طلبك بالتفصيل…'
                                      : 'Describe what you need…')
                                  : (isAr
                                      ? 'النطاق أو تعليمات إضافية (مثال: الوحدة الأولى فقط)'
                                      : 'Scope or extra notes (optional)'),
                            ),
                          ),
                          const SizedBox(height: 10),
                          FilledButton.icon(
                            onPressed: (_selectedIds.isEmpty ||
                                    _isProcessing ||
                                    _exceedsBatchLimit)
                                ? null
                                : _generateDocument,
                            icon: const Icon(Icons.auto_awesome_outlined),
                            label: Text(
                              isAr
                                  ? 'إنشاء المذكرة والمراجعة (${_selectedIds.length})'
                                  : 'Generate & Review (${_selectedIds.length})',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (_isProcessing)
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.black54,
                  child: Center(
                    child: Card(
                      margin: const EdgeInsets.all(24),
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const CircularProgressIndicator(),
                            const SizedBox(height: 16),
                            Text(
                              _progressLabel,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

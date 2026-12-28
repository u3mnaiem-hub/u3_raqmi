import 'package:flutter/material.dart';

import '../../../curriculum/data/curriculum_library_store.dart';
import '../../../ocr/data/gemini_ocr_engine.dart';

class AutoSolveRequest {
  const AutoSolveRequest({
    required this.mode,
    this.selectedReferences = const [],
    this.extraInstructions = '',
  });

  final AutoSolveMode mode;
  final List<CurriculumItem> selectedReferences;
  final String extraInstructions;
}

class AutoSolveSheet extends StatefulWidget {
  const AutoSolveSheet({
    super.key,
    required this.isArabic,
  });

  final bool isArabic;

  @override
  State<AutoSolveSheet> createState() => _AutoSolveSheetState();
}

class _AutoSolveSheetState extends State<AutoSolveSheet> {
  AutoSolveMode _mode = AutoSolveMode.inline;
  bool _useCurriculumRef = false;
  bool _loadingRefs = false;
  List<CurriculumItem> _libraryItems = const [];
  final Set<String> _selectedIds = <String>{};
  final TextEditingController _extraController = TextEditingController();

  @override
  void dispose() {
    _extraController.dispose();
    super.dispose();
  }

  Future<void> _loadReferences() async {
    setState(() => _loadingRefs = true);
    try {
      final loaded = await CurriculumLibraryStore().loadAll();
      final existing = loaded.where((e) => e.exists).toList();
      if (!mounted) return;
      setState(() {
        _libraryItems = existing;
        _loadingRefs = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _libraryItems = const [];
        _loadingRefs = false;
      });
    }
  }

  int get _selectedTotalBytes {
    var total = 0;
    for (final item in _libraryItems) {
      if (_selectedIds.contains(item.id)) {
        total += item.sizeBytes;
      }
    }
    return total;
  }

  bool get _exceedsLimit =>
      _selectedTotalBytes > CurriculumLibraryStore.maxTotalBatchBytes;

  @override
  Widget build(BuildContext context) {
    final isAr = widget.isArabic;
    final theme = Theme.of(context);
    final selectedItems = _useCurriculumRef
        ? _libraryItems.where((e) => _selectedIds.contains(e.id)).toList()
        : const <CurriculumItem>[];

    return Directionality(
      textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.psychology_outlined, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isAr
                          ? 'حل أسئلة المذكرة تلقائياً'
                          : 'Auto-Solve Worksheet Questions',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                isAr ? 'طريقة عرض الإجابات:' : 'Answer layout mode:',
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 8),
              SegmentedButton<AutoSolveMode>(
                segments: [
                  ButtonSegment<AutoSolveMode>(
                    value: AutoSolveMode.inline,
                    icon: const Icon(Icons.format_list_bulleted),
                    label: Text(isAr ? 'تحت كل سؤال' : 'Under each Q'),
                  ),
                  ButtonSegment<AutoSolveMode>(
                    value: AutoSolveMode.answerKey,
                    icon: const Icon(Icons.fact_check_outlined),
                    label: Text(isAr ? 'مفتاح إجابة' : 'Answer key'),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (selection) {
                  setState(() => _mode = selection.first);
                },
              ),
              const SizedBox(height: 6),
              Text(
                _mode == AutoSolveMode.inline
                    ? (isAr
                        ? 'تظهر الإجابة مباشرة أسفل كل سؤال (مناسب للمراجعة والمذاكرة).'
                        : 'Shows the answer directly under each question (great for studying).')
                    : (isAr
                        ? 'تبقى الأسئلة بدون حل أولاً، ثم تبدأ صفحة «نموذج الإجابة» برقم السؤال وإجابته المختصرة.'
                        : 'Keeps all questions untouched first, then adds an Answer Key page at the end.'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: _useCurriculumRef,
                onChanged: (value) {
                  setState(() => _useCurriculumRef = value);
                  if (value && _libraryItems.isEmpty && !_loadingRefs) {
                    _loadReferences();
                  }
                },
                title: Text(
                  isAr
                      ? 'إرفاق مرجع من مكتبة المناهج (اختياري)'
                      : 'Attach curriculum PDF reference (optional)',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  isAr
                      ? 'عند الإيقاف سيتم الحل مباشرة بالذكاء الاصطناعي بدون ملفات إضافية.'
                      : 'When off, Gemini solves directly using standard academic knowledge.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              if (_useCurriculumRef) ...[
                if (_loadingRefs)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_libraryItems.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      isAr
                          ? 'لا توجد ملفات PDF في مكتبة المناهج حالياً. يمكنك إضافة ملفات من الشاشة الرئيسية → مكتبة المناهج، أو إيقاف الخيار للحل المباشر.'
                          : 'No PDF files in your Curriculum Library yet. Add files from Home → Curriculum Library, or turn off this toggle to solve directly.',
                      style: theme.textTheme.bodySmall,
                    ),
                  )
                else ...[
                  Text(
                    isAr
                        ? 'الحجم المحدد: ${CurriculumItem.formatFileSize(_selectedTotalBytes)} / 200 MB (يدعم الملفات الكبيرة عبر Gemini Files API)'
                        : 'Selected: ${CurriculumItem.formatFileSize(_selectedTotalBytes)} / 200 MB (Gemini Files API enabled)',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: _exceedsLimit
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 180),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: _libraryItems.length,
                      itemBuilder: (ctx, idx) {
                        final item = _libraryItems[idx];
                        final checked = _selectedIds.contains(item.id);
                        return CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: checked,
                          onChanged: (val) {
                            setState(() {
                              if (val == true) {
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
                          ),
                          subtitle: Text(
                            '${item.category} • ${item.formattedSize}',
                            style: theme.textTheme.bodySmall,
                          ),
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 4),
              TextField(
                controller: _extraController,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: isAr
                      ? 'تعليمات إضافية (اختياري)'
                      : 'Extra instructions (optional)',
                  hintText: isAr
                      ? 'مثال: اشرح خطوات الحل في مسائل الرياضيات'
                      : 'e.g. Show step-by-step math work',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.tertiaryContainer.withOpacity(0.5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 18,
                      color: theme.colorScheme.onTertiaryContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isAr
                            ? 'سيتم حفظ النتيجة كنسخة جديدة دون تعديل المستند الأصلي. الإجابات مقترحة بالذكاء الاصطناعي ويُنصح بمراجعتها.'
                            : 'Saved as a new document without altering the original. AI answers should be reviewed.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onTertiaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _exceedsLimit
                    ? null
                    : () {
                        Navigator.of(context).pop(
                          AutoSolveRequest(
                            mode: _mode,
                            selectedReferences: selectedItems,
                            extraInstructions: _extraController.text.trim(),
                          ),
                        );
                      },
                icon: const Icon(Icons.auto_awesome),
                label: Text(
                  isAr
                      ? 'حل الأسئلة وإنشاء نسخة محلولة'
                      : 'Solve & Create Solved Copy',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/security/secure_key_storage.dart';
import '../../../core/storage/app_preferences.dart';
import '../../../core/widgets/glass_widgets.dart';
import '../../../l10n/app_localizations.dart';
import '../../documents/presentation/document_providers.dart';
import '../../export/data/preset_io_service.dart';
import '../../export/domain/export_options.dart';
import '../../export/presentation/widgets/template_selector_widget.dart';
import '../../review/presentation/export_preview_screen.dart';
import '../data/full_backup_service.dart';

class AppPreferencesNotifier extends StateNotifier<AppPreferencesData> {
  AppPreferencesNotifier(this._storage) : super(const AppPreferencesData()) {
    _hydrate();
  }

  final AppPreferencesStorage _storage;

  Future<void> _hydrate() async {
    state = await _storage.load();
  }

  Future<void> update(AppPreferencesData next) async {
    state = next;
    await _storage.save(next);
  }

  Future<void> incrementDailyUsage(int delta) async {
    final today = AppPreferencesData.todayKey();
    final current = state.usageDateKey == today ? state.dailyPagesProcessed : 0;
    await update(
      state.copyWith(
        usageDateKey: today,
        dailyPagesProcessed: current + delta,
      ),
    );
  }
}

final appPreferencesProvider =
    StateNotifierProvider<AppPreferencesNotifier, AppPreferencesData>((ref) {
  return AppPreferencesNotifier(AppPreferencesStorage());
});

final appLocaleProvider = Provider<Locale>(
  (ref) => Locale(ref.watch(appPreferencesProvider).languageCode),
);
final appThemeModeProvider = Provider<ThemeMode>(
  (ref) => ref.watch(appPreferencesProvider).themeMode,
);
final fastModeProvider = Provider<bool>(
  (ref) => ref.watch(appPreferencesProvider).fastMode,
);
final highAccuracyModeProvider = Provider<bool>(
  (ref) => ref.watch(appPreferencesProvider).highAccuracyMode,
);
final preserveLineBreaksProvider = Provider<bool>(
  (ref) => ref.watch(appPreferencesProvider).preserveLineBreaks,
);

final allowHeadingRewriteProvider = Provider<bool>(
  (ref) => ref.watch(appPreferencesProvider).allowHeadingRewrite,
);
final exportFormattingProvider = Provider<ExportFormattingOptions>(
  (ref) => ref.watch(appPreferencesProvider).formatting,
);

/// Settings screen (Glassmorphism UI).
/// Language & Dark/Light theme controls were intentionally moved to the two
/// compact icons in the Home screen header per user request.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _storage = SecureKeyStorage();
  final _geminiKeyCtrl = TextEditingController();
  final _visionKeyCtrl = TextEditingController();
  final _backendUrlCtrl = TextEditingController();
  final _headerTextCtrl = TextEditingController();
  final _headerRightCtrl = TextEditingController();
  final _headerLeftCtrl = TextEditingController();
  final _watermarkCtrl = TextEditingController();
  final _footerWebsiteCtrl = TextEditingController();
  final _footerRightCtrl = TextEditingController();
  final _footerCenterCtrl = TextEditingController();
  final _footerLeftCtrl = TextEditingController();
  final _coverTitleCtrl = TextEditingController();
  final _coverSubtitleCtrl = TextEditingController();
  final _modelCtrl =
      TextEditingController(text: AppConstants.defaultGeminiModel);
  bool _testingKey = false;
  bool _backingUp = false;
  String? _keyStatusMsg;
  bool _keyStatusOk = false;

  @override
  void initState() {
    super.initState();
    final fmt = ref.read(exportFormattingProvider);
    _syncControllersFromFormatting(fmt);
    _load();
  }

  void _syncControllersFromFormatting(ExportFormattingOptions fmt) {
    _headerTextCtrl.text = fmt.headerText;
    _headerRightCtrl.text = fmt.headerRightText;
    _headerLeftCtrl.text = fmt.headerLeftText;
    _watermarkCtrl.text = fmt.watermarkText;
    _footerWebsiteCtrl.text = fmt.customFooterWebsite;
    _footerRightCtrl.text = fmt.footerRightText;
    _footerCenterCtrl.text = fmt.footerCenterText;
    _footerLeftCtrl.text = fmt.footerLeftText;
    _coverTitleCtrl.text = fmt.coverTitle;
    _coverSubtitleCtrl.text = fmt.coverSubtitle;
  }

  Future<void> _load() async {
    _geminiKeyCtrl.text = await _storage.readGeminiApiKey() ?? '';
    _visionKeyCtrl.text = await _storage.readVisionApiKey() ?? '';
    _backendUrlCtrl.text = await _storage.readBackendUrl() ?? '';
    _modelCtrl.text =
        await _storage.readGeminiModel() ?? AppConstants.defaultGeminiModel;
    if (mounted) setState(() {});
  }

  Future<void> _saveKeys() async {
    await _storage.writeGeminiApiKey(_geminiKeyCtrl.text);
    await _storage.writeVisionApiKey(_visionKeyCtrl.text);
    await _storage.writeBackendUrl(_backendUrlCtrl.text);
    await _storage.writeGeminiModel(_modelCtrl.text);
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _geminiKeyCtrl.text.trim().isNotEmpty
                ? 'تم حفظ مفتاح Gemini بنجاح — وضع الأونلاين مفعّل الآن ✓'
                : 'تم حفظ الإعدادات',
          ),
        ),
      );
    }
  }

  Future<void> _testGeminiKey() async {
    final key = _geminiKeyCtrl.text.trim();
    if (key.isEmpty) {
      setState(() {
        _keyStatusOk = false;
        _keyStatusMsg = 'الرجاء لصق مفتاح Gemini API أولاً.';
      });
      return;
    }
    await _storage.writeGeminiApiKey(key);
    await _storage.writeGeminiModel(_modelCtrl.text);
    setState(() {
      _testingKey = true;
      _keyStatusMsg = 'جاري اختبار الاتصال بـ Gemini…';
    });
    try {
      final resp = await http
          .get(
            Uri.parse(
              'https://generativelanguage.googleapis.com/v1beta/models?key=$key',
            ),
          )
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        setState(() {
          _keyStatusOk = true;
          _keyStatusMsg = '✅ المفتاح صحيح ويعمل — وضع الأونلاين جاهز الآن!';
        });
      } else {
        setState(() {
          _keyStatusOk = false;
          _keyStatusMsg =
              '❌ المفتاح مرفوض من Google (HTTP ${resp.statusCode}). تأكد من نسخه كاملاً بدون مسافات.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _keyStatusOk = false;
        _keyStatusMsg = '❌ تعذر الاتصال بالإنترنت: $e';
      });
    } finally {
      if (mounted) setState(() => _testingKey = false);
    }
  }

  @override
  void dispose() {
    _geminiKeyCtrl.dispose();
    _visionKeyCtrl.dispose();
    _backendUrlCtrl.dispose();
    _headerTextCtrl.dispose();
    _headerRightCtrl.dispose();
    _headerLeftCtrl.dispose();
    _watermarkCtrl.dispose();
    _footerWebsiteCtrl.dispose();
    _footerRightCtrl.dispose();
    _footerCenterCtrl.dispose();
    _footerLeftCtrl.dispose();
    _coverTitleCtrl.dispose();
    _coverSubtitleCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirmSaveFavorite({
    required BuildContext context,
    required AppPreferencesData prefs,
    required AppPreferencesNotifier notifier,
    required ExportFormattingOptions fmt,
    required bool isAr,
  }) async {
    final report = fmt.buildAvailabilityReport(isAr: isAr);

    String slotLabel(HorizontalSlot s) => switch (s) {
          HorizontalSlot.right => isAr ? 'يمين' : 'Right',
          HorizontalSlot.center => isAr ? 'منتصف' : 'Center',
          HorizontalSlot.left => isAr ? 'يسار' : 'Left',
        };

    Widget buildSlotGrid(
      String title,
      Map<HorizontalSlot, List<String>> slots,
    ) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              HorizontalSlot.right,
              HorizontalSlot.center,
              HorizontalSlot.left,
            ].map((s) {
              final items = slots[s] ?? const [];
              final isEmpty = items.isEmpty;
              return Expanded(
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: isEmpty
                        ? Colors.green.withOpacity(0.10)
                        : Colors.blue.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isEmpty
                          ? Colors.green.withOpacity(0.4)
                          : Colors.blue.withOpacity(0.4),
                    ),
                  ),
                  child: Column(
                    children: [
                      Text(
                        slotLabel(s),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isEmpty
                            ? (isAr ? 'متاح' : 'Available')
                            : items.join(' + '),
                        textAlign: TextAlign.center,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          color: isEmpty ? Colors.green.shade700 : null,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      );
    }

    final nameCtrl = TextEditingController();
    String? nameError;

    final enteredName = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.star_rounded, color: Colors.amber),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isAr
                      ? 'حفظ تنسيق في المفضلة'
                      : 'Save Formatting Preset',
                  style: const TextStyle(fontSize: 16),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) {
                    if (nameError != null) {
                      setDialogState(() => nameError = null);
                    }
                  },
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    isDense: true,
                    labelText:
                        isAr ? 'اسم التنسيق المفضل *' : 'Favorite Preset Name *',
                    hintText: isAr
                        ? 'مثال: مذكرة عربي - غلاف أزرق'
                        : 'e.g. Arabic Notes - Blue Cover',
                    errorText: nameError,
                  ),
                ),
                const SizedBox(height: 14),
                buildSlotGrid(
                  isAr ? 'خانات رأس الصفحة (Header):' : 'Header Slots:',
                  report.headerSlots,
                ),
                const SizedBox(height: 12),
                buildSlotGrid(
                  isAr ? 'خانات تذييل الصفحة (Footer):' : 'Footer Slots:',
                  report.footerSlots,
                ),
                if (report.availableNotes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    isAr ? '✅ المتاح والمفعّل:' : '✅ Available & Active:',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                      color: Colors.green.shade700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  ...report.availableNotes.map(
                    (n) => Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text('• $n', style: const TextStyle(fontSize: 12)),
                    ),
                  ),
                ],
                if (report.unavailableNotes.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    isAr ? '⚠️ غير متاح / تنبيهات:' : '⚠️ Unavailable / Notes:',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                      color: Colors.orange.shade800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  ...report.unavailableNotes.map(
                    (n) => Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text('• $n', style: const TextStyle(fontSize: 12)),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: Text(isAr ? 'رجوع للتعديل' : 'Edit First'),
            ),
            FilledButton.icon(
              onPressed: () {
                final trimmed = nameCtrl.text.trim();
                if (trimmed.isEmpty) {
                  setDialogState(() {
                    nameError = isAr
                        ? 'يرجى كتابة اسم للتنسيق المفضل'
                        : 'Please enter a preset name';
                  });
                  return;
                }
                Navigator.of(ctx).pop(trimmed);
              },
              icon: const Icon(Icons.star, size: 17),
              label: Text(isAr ? 'تأكيد الحفظ' : 'Confirm Save'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();

    if (enteredName == null || enteredName.isEmpty || !context.mounted) return;
    final nowIso = DateTime.now().toIso8601String();
    final updatedList = List<NamedFormattingPreset>.from(prefs.favoritePresets);
    final existingIdx = updatedList.indexWhere(
      (p) => p.name.trim().toLowerCase() == enteredName.toLowerCase(),
    );
    final savedPreset = NamedFormattingPreset(
      id: existingIdx >= 0
          ? updatedList[existingIdx].id
          : 'preset_${DateTime.now().microsecondsSinceEpoch}',
      name: enteredName,
      formatting: fmt,
      createdAtIso: nowIso,
    );
    if (existingIdx >= 0) {
      updatedList[existingIdx] = savedPreset;
    } else {
      updatedList.insert(0, savedPreset);
    }

    await notifier.update(
      prefs.copyWith(
        favoriteFormatting: fmt,
        favoritePresets: updatedList,
      ),
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isAr
              ? 'تم حفظ التنسيق «$enteredName» في المفضلة ★'
              : 'Saved preset "$enteredName" to favorites ★',
        ),
        action: SnackBarAction(
          label: isAr ? 'تصدير' : 'Export',
          onPressed: () => _exportFavoritePreset(
            context: context,
            preset: savedPreset,
            isAr: isAr,
          ),
        ),
      ),
    );
  }

  Future<void> _applyFavoritePreset({
    required BuildContext context,
    required NamedFormattingPreset preset,
    required AppPreferencesData prefs,
    required AppPreferencesNotifier notifier,
    required bool isAr,
  }) async {
    _syncControllersFromFormatting(preset.formatting);
    await notifier.update(prefs.copyWith(formatting: preset.formatting));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isAr
              ? 'تم تطبيق التنسيق «${preset.name}» ✓'
              : 'Applied preset "${preset.name}" ✓',
        ),
      ),
    );
  }

  Future<void> _exportFavoritePreset({
    required BuildContext context,
    required NamedFormattingPreset preset,
    required bool isAr,
  }) async {
    try {
      final bytes = await PresetIoService.encodePresetBundle(preset);
      final fileName = PresetIoService.buildSafeFileName(preset.name);
      if (!context.mounted) return;

      final action = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isAr
                      ? 'تصدير التنسيق «${preset.name}»'
                      : 'Export Preset "${preset.name}"',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isAr
                      ? 'يتم حفظ جميع إعدادات التنسيق والصور المرفقة (اللوجو و QR والغلاف) داخل ملف واحد جاهز للاستيراد في أي نسخة جديدة من البرنامج.'
                      : 'Saves all formatting settings and embedded images (logo, QR, cover) into one portable file for future app versions.',
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: () => Navigator.of(ctx).pop('save'),
                  icon: const Icon(Icons.save_alt_rounded),
                  label: Text(
                    isAr
                        ? 'حفظ على الجهاز (ملف خارجي)'
                        : 'Save to Device (External File)',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(ctx).pop('share'),
                  icon: const Icon(Icons.share_outlined),
                  label: Text(
                    isAr
                        ? 'مشاركة الملف (واتساب / درايف / إيميل)'
                        : 'Share File (Drive / WhatsApp / Email)',
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      if (action == null || !context.mounted) return;

      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/$fileName');
      await tempFile.writeAsBytes(bytes, flush: true);

      if (action == 'save') {
        final savedPath = await FilePicker.platform.saveFile(
          dialogTitle: isAr ? 'حفظ ملف التنسيق المفضل' : 'Save Formatting Preset',
          fileName: fileName,
          bytes: bytes,
        );
        if (!context.mounted) return;
        if (savedPath != null && savedPath.isNotEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isAr
                    ? 'تم تصدير وحفظ التنسيق بنجاح: $fileName'
                    : 'Preset exported & saved: $fileName',
              ),
              action: SnackBarAction(
                label: isAr ? 'مشاركة' : 'Share',
                onPressed: () => Share.shareXFiles(
                  [XFile(tempFile.path)],
                  subject: preset.name,
                ),
              ),
            ),
          );
        }
      } else {
        await Share.shareXFiles(
          [XFile(tempFile.path)],
          subject: preset.name,
        );
      }
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr ? 'تعذر تصدير التنسيق: $e' : 'Failed to export preset: $e',
          ),
        ),
      );
    }
  }

  Future<void> _importFavoritePreset({
    required BuildContext context,
    required AppPreferencesData prefs,
    required AppPreferencesNotifier notifier,
    required bool isAr,
  }) async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        dialogTitle:
            isAr ? 'اختر ملف تنسيق مفضل (.u3preset.json)' : 'Pick Preset File',
        type: FileType.any,
        withData: true,
      );
      if (picked == null || picked.files.isEmpty) return;

      final file = picked.files.first;
      Uint8List? bytes = file.bytes;
      if (bytes == null && file.path != null) {
        bytes = await File(file.path!).readAsBytes();
      }
      if (bytes == null || bytes.isEmpty) {
        throw Exception(isAr ? 'الملف فارغ' : 'Empty file');
      }

      final docsDir = await getApplicationDocumentsDirectory();
      final assetsDir = Directory('${docsDir.path}/u3_preset_assets');
      final imported = await PresetIoService.decodePresetBundle(
        bytes,
        assetsTargetDir: assetsDir,
      );

      final updatedList =
          List<NamedFormattingPreset>.from(prefs.favoritePresets);
      final existingIdx = updatedList.indexWhere(
        (p) => p.name.trim().toLowerCase() == imported.name.trim().toLowerCase(),
      );
      if (existingIdx >= 0) {
        updatedList[existingIdx] = imported;
      } else {
        updatedList.insert(0, imported);
      }

      _syncControllersFromFormatting(imported.formatting);
      await notifier.update(
        prefs.copyWith(
          formatting: imported.formatting,
          favoriteFormatting: imported.formatting,
          favoritePresets: updatedList,
        ),
      );

      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr
                ? 'تم استيراد وتطبيق التنسيق «${imported.name}» بنجاح ✓'
                : 'Imported & applied preset "${imported.name}" ✓',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr
                ? 'تعذر استيراد ملف التنسيق (تأكد أنه ملف تنسيق U3 صحيح): $e'
                : 'Failed to import preset file: $e',
          ),
        ),
      );
    }
  }

  Future<void> _deleteFavoritePreset({
    required BuildContext context,
    required NamedFormattingPreset preset,
    required AppPreferencesData prefs,
    required AppPreferencesNotifier notifier,
    required bool isAr,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isAr ? 'حذف التنسيق المفضل' : 'Delete Favorite Preset'),
        content: Text(
          isAr
              ? 'هل تريد حذف التنسيق «${preset.name}» من المفضلة؟'
              : 'Remove "${preset.name}" from favorites?',
        ),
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
    if (confirmed != true || !context.mounted) return;
    final updated =
        prefs.favoritePresets.where((p) => p.id != preset.id).toList();
    await notifier.update(prefs.copyWith(favoritePresets: updated));
  }

  String _presetSummaryLine(ExportFormattingOptions f, bool isAr) {
    final parts = <String>[f.paperSize.label, f.arabicFontFamily];
    if (f.hasHeaderLogo) parts.add(isAr ? 'لوجو' : 'Logo');
    if (f.hasFooterQrCode) parts.add('QR');
    if (f.hasCoverContent) parts.add(isAr ? 'غلاف' : 'Cover');
    return parts.join(' • ');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final prefs = ref.watch(appPreferencesProvider);
    final notifier = ref.read(appPreferencesProvider.notifier);
    final isAr = prefs.languageCode == 'ar';
    final fmt = prefs.formatting;

    void updateFmt(ExportFormattingOptions next) {
      notifier.update(prefs.copyWith(formatting: next));
    }

    return GlassScaffoldBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(l10n.settings),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
          children: [
            GlassContainer(
              borderRadius: 20,
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: ListTile(
                leading: const Icon(Icons.analytics_outlined),
                title: Text(
                  isAr
                      ? 'استخدام اليوم: ${prefs.effectiveTodayCount} صفحة'
                      : 'Today\'s usage: ${prefs.effectiveTodayCount} page(s)',
                ),
                subtitle: Text(
                  isAr
                      ? 'الصور تُعالج لحظياً ولا تُحفظ على أي خادم سحابي (كاش ذكي لمنع التكرار).'
                      : 'Images are processed transiently and never stored server-side.',
                ),
              ),
            ),
            const SizedBox(height: 12),

            // OCR Performance & Line Breaks
            GlassContainer(
              borderRadius: 20,
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  SwitchListTile(
                    title: Text(
                      isAr
                          ? 'الوضع السريع (مرحلة واحدة — أسرع للملفات الكبيرة)'
                          : 'Fast mode (single pass — faster for large docs)',
                    ),
                    subtitle: Text(
                      isAr
                          ? 'يتخطى مرحلة التدقيق الثانية لتوفير 50% من الوقت والحصة'
                          : 'Skips Pass 2 verification to save 50% time and quota',
                    ),
                    value: prefs.fastMode,
                    onChanged: (v) =>
                        notifier.update(prefs.copyWith(fastMode: v)),
                  ),
                  SwitchListTile(
                    title: Text(l10n.preserveLineBreaks),
                    value: prefs.preserveLineBreaks,
                    onChanged: (v) =>
                        notifier.update(prefs.copyWith(preserveLineBreaks: v)),
                  ),
                  SwitchListTile(
                    title: Text(
                      isAr
                          ? 'تحسين وإعادة صياغة العناوين'
                          : 'Enhance & Rewrite Headings',
                    ),
                    subtitle: Text(
                      isAr
                          ? 'يسمح بتوضيح وتنظيم العناوين تلقائياً؛ أغلقه للنقل الحرفي الكامل بدون تعديل.'
                          : 'Allows polishing headings automatically; turn off for strict verbatim headings.',
                    ),
                    value: prefs.allowHeadingRewrite,
                    onChanged: (v) =>
                        notifier.update(prefs.copyWith(allowHeadingRewrite: v)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Page & Formatting Options
            GlassContainer(
              borderRadius: 20,
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Text(
                      isAr
                          ? 'تنسيق وإعدادات الصفحة (Word / PDF)'
                          : 'Export Page & Formatting Settings',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  // Save / Import / Manage Named Favorite Formatting Presets
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: () => _confirmSaveFavorite(
                              context: context,
                              prefs: prefs,
                              notifier: notifier,
                              fmt: fmt,
                              isAr: isAr,
                            ),
                            icon: const Icon(Icons.star_outline, size: 17),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                isAr ? 'حفظ في المفضلة' : 'Save Favorite',
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _importFavoritePreset(
                              context: context,
                              prefs: prefs,
                              notifier: notifier,
                              isAr: isAr,
                            ),
                            icon: const Icon(Icons.file_download_outlined, size: 17),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                isAr ? 'استيراد تنسيق' : 'Import Preset',
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (prefs.favoritePresets.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withOpacity(0.35),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Theme.of(context)
                                .colorScheme
                                .outlineVariant
                                .withOpacity(0.5),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                              child: Text(
                                isAr
                                    ? 'التنسيقات المفضلة المحفوظة (${prefs.favoritePresets.length})'
                                    : 'Saved Favorite Presets (${prefs.favoritePresets.length})',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            ...prefs.favoritePresets.map((preset) {
                              return ListTile(
                                dense: true,
                                visualDensity: VisualDensity.compact,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 0,
                                ),
                                leading: const Icon(
                                  Icons.star_rounded,
                                  color: Colors.amber,
                                  size: 20,
                                ),
                                title: Text(
                                  preset.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Text(
                                  _presetSummaryLine(preset.formatting, isAr),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11),
                                ),
                                onTap: () => _applyFavoritePreset(
                                  context: context,
                                  preset: preset,
                                  prefs: prefs,
                                  notifier: notifier,
                                  isAr: isAr,
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: isAr ? 'تطبيق التنسيق' : 'Apply',
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(
                                        Icons.auto_fix_high,
                                        size: 18,
                                      ),
                                      onPressed: () => _applyFavoritePreset(
                                        context: context,
                                        preset: preset,
                                        prefs: prefs,
                                        notifier: notifier,
                                        isAr: isAr,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: isAr
                                          ? 'تصدير وحفظ خارج التطبيق'
                                          : 'Export & Save Outside App',
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(
                                        Icons.ios_share_rounded,
                                        size: 18,
                                      ),
                                      onPressed: () => _exportFavoritePreset(
                                        context: context,
                                        preset: preset,
                                        isAr: isAr,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: isAr ? 'حذف' : 'Delete',
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        size: 18,
                                        color: Colors.redAccent,
                                      ),
                                      onPressed: () => _deleteFavoritePreset(
                                        context: context,
                                        preset: preset,
                                        prefs: prefs,
                                        notifier: notifier,
                                        isAr: isAr,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        isAr
                            ? 'احفظ تنسيقاتك المفضلة بأسماء مخصصة ويمكنك تصديرها كملف خارجي واستيرادها في أي نسخة جديدة من البرنامج.'
                            : 'Save named favorite presets and export them as portable files for future app versions.',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ListTile(
                    title: Text(isAr ? 'نظام التخطيط والورق' : 'Page Layout Mode'),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: SegmentedButton<bool>(
                        segments: [
                          ButtonSegment(
                            value: true,
                            icon: const Icon(Icons.auto_awesome_outlined),
                            label: Text(isAr ? 'التنسيق الذكي' : 'Smart Reflow'),
                          ),
                          ButtonSegment(
                            value: false,
                            icon: const Icon(Icons.article_outlined),
                            label: Text(
                              isAr ? 'تنسيق الصفحة الأصلية' : 'Original',
                            ),
                          ),
                        ],
                        selected: {fmt.smartReflowLayout},
                        onSelectionChanged: (s) =>
                            updateFmt(fmt.copyWith(smartReflowLayout: s.first)),
                      ),
                    ),
                  ),
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: TemplateSelectorSection(
                      formatting: fmt,
                      isAr: isAr,
                      onChanged: updateFmt,
                      showSliders: true,
                    ),
                  ),
                  ListTile(
                    title: Text(
                      isAr
                          ? 'حجم الورق (الافتراضي A4)'
                          : 'Paper Size (default A4)',
                    ),
                    trailing: DropdownButton<PaperSizeOption>(
                      value: fmt.paperSize,
                      onChanged: (v) {
                        if (v != null) updateFmt(fmt.copyWith(paperSize: v));
                      },
                      items: PaperSizeOption.values
                          .map(
                            (p) => DropdownMenuItem(
                              value: p,
                              child: Text(p.label),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                  ListTile(
                    title: Text(
                      isAr ? 'الخط العربي في Word' : 'Arabic Font (DOCX)',
                    ),
                    trailing: DropdownButton<String>(
                      value: ExportFormattingOptions.supportedArabicFonts
                              .contains(fmt.arabicFontFamily)
                          ? fmt.arabicFontFamily
                          : 'Arial',
                      onChanged: (v) {
                        if (v != null) {
                          updateFmt(fmt.copyWith(arabicFontFamily: v));
                        }
                      },
                      items: ExportFormattingOptions.supportedArabicFonts
                          .map(
                            (f) => DropdownMenuItem(value: f, child: Text(f)),
                          )
                          .toList(),
                    ),
                  ),
                  ListTile(
                    title: Text(
                      isAr
                          ? 'المسافة بين السطور (${fmt.lineSpacing.toStringAsFixed(1)})'
                          : 'Line Spacing (${fmt.lineSpacing.toStringAsFixed(1)})',
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: SegmentedButton<double>(
                        segments: const [
                          ButtonSegment(value: 0.5, label: Text('0.5')),
                          ButtonSegment(value: 1.0, label: Text('1')),
                          ButtonSegment(value: 1.5, label: Text('1.5')),
                          ButtonSegment(value: 2.0, label: Text('2')),
                        ],
                        selected: {
                          [0.5, 1.0, 1.5, 2.0].reduce(
                            (a, b) => (fmt.lineSpacing - a).abs() <=
                                    (fmt.lineSpacing - b).abs()
                                ? a
                                : b,
                          ),
                        },
                        onSelectionChanged: (s) =>
                            updateFmt(fmt.copyWith(lineSpacing: s.first)),
                      ),
                    ),
                  ),
                  ListTile(
                    title: Text(
                      isAr
                          ? 'حجم الخط الأساسي (${fmt.bodyFontSizePt.round()} pt)'
                          : 'Base Font Size (${fmt.bodyFontSizePt.round()} pt)',
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: SegmentedButton<double>(
                        segments: const [
                          ButtonSegment(value: 9.0, label: Text('9')),
                          ButtonSegment(value: 11.0, label: Text('11')),
                          ButtonSegment(value: 14.0, label: Text('14')),
                          ButtonSegment(value: 17.0, label: Text('17')),
                        ],
                        selected: {
                          [9.0, 11.0, 14.0, 17.0].reduce(
                            (a, b) => (fmt.bodyFontSizePt - a).abs() <=
                                    (fmt.bodyFontSizePt - b).abs()
                                ? a
                                : b,
                          ),
                        },
                        onSelectionChanged: (s) =>
                            updateFmt(fmt.copyWith(bodyFontSizePt: s.first)),
                      ),
                    ),
                  ),
                  _buildSlotSelector(
                    title: isAr
                        ? 'موضع عنوان الصفحة الرئيسي'
                        : 'Main Title Alignment',
                    value: fmt.titleAlignment,
                    isAr: isAr,
                    onChanged: (slot) =>
                        updateFmt(fmt.copyWith(titleAlignment: slot)),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => ExportPreviewScreen(
                              documentTitle:
                                  isAr ? 'معاينة التنسيق' : 'Format Preview',
                              pages: ExportPreviewScreen.samplePages(),
                              options: ExportOptions(
                                mode: fmt.smartReflowLayout
                                    ? ExportLayoutMode.flow
                                    : ExportLayoutMode.exactPosition,
                                format: ExportFormat.pdf,
                                preserveLineBreaks: prefs.preserveLineBreaks,
                                arabicFontFamily: fmt.arabicFontFamily,
                                formatting: fmt,
                              ),
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.preview_rounded),
                      label: Text(
                        isAr
                            ? 'معاينة شكل الصفحة بكامل الشاشة'
                            : 'Full-screen page preview',
                      ),
                    ),
                  ),
                  ListTile(
                    title: Text(isAr ? 'اتجاه الصفحة' : 'Page Orientation'),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: SegmentedButton<PageOrientationOption>(
                        segments: [
                          ButtonSegment(
                            value: PageOrientationOption.portrait,
                            icon: const Icon(Icons.stay_current_portrait),
                            label: Text(isAr ? 'طولي' : 'Portrait'),
                          ),
                          ButtonSegment(
                            value: PageOrientationOption.landscape,
                            icon: const Icon(Icons.stay_current_landscape),
                            label: Text(isAr ? 'عرضي' : 'Landscape'),
                          ),
                        ],
                        selected: {fmt.orientation},
                        onSelectionChanged: (s) =>
                            updateFmt(fmt.copyWith(orientation: s.first)),
                      ),
                    ),
                  ),
                  ListTile(
                    title: Text(
                      isAr
                          ? 'مساحة الهوامش: ${fmt.marginMm.round()} مم'
                          : 'Page Margins: ${fmt.marginMm.round()} mm',
                    ),
                    subtitle: Slider(
                      min: 5,
                      max: 40,
                      divisions: 35,
                      value: fmt.marginMm.clamp(5, 40),
                      label: '${fmt.marginMm.round()} mm',
                      onChanged: (v) => updateFmt(fmt.copyWith(marginMm: v)),
                    ),
                  ),
                  ListTile(
                    title: Text(
                      isAr
                          ? 'ارتفاع تذييل الصفحة: ${fmt.footerHeightMm.round()} مم'
                          : 'Footer Height: ${fmt.footerHeightMm.round()} mm',
                      style: const TextStyle(fontSize: 13.5),
                    ),
                    subtitle: Slider(
                      min: 5,
                      max: 30,
                      divisions: 25,
                      value: fmt.footerHeightMm.clamp(5, 30),
                      label: '${fmt.footerHeightMm.round()} mm',
                      onChanged: (v) =>
                          updateFmt(fmt.copyWith(footerHeightMm: v)),
                    ),
                  ),
                  ListTile(
                    title: Text(
                      isAr
                          ? 'رأس الصفحة (Header — يمين / منتصف / يسار)'
                          : 'Page Header (Right / Center / Left)',
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SegmentedButton<PageHeaderMode>(
                            segments: [
                              ButtonSegment(
                                value: PageHeaderMode.none,
                                label: Text(isAr ? 'بدون' : 'None'),
                              ),
                              ButtonSegment(
                                value: PageHeaderMode.firstPageOnly,
                                label: Text(isAr ? 'الأولى فقط' : 'First Only'),
                              ),
                              ButtonSegment(
                                value: PageHeaderMode.allPages,
                                label: Text(isAr ? 'كل الصفحات' : 'All Pages'),
                              ),
                            ],
                            selected: {fmt.headerMode},
                            onSelectionChanged: (s) =>
                                updateFmt(fmt.copyWith(headerMode: s.first)),
                          ),
                          if (fmt.headerMode != PageHeaderMode.none) ...[
                            const SizedBox(height: 10),
                            TextField(
                              controller: _headerRightCtrl,
                              onChanged: (v) =>
                                  updateFmt(fmt.copyWith(headerRightText: v)),
                              decoration: InputDecoration(
                                border: const OutlineInputBorder(),
                                isDense: true,
                                labelText: isAr
                                    ? 'نص يمين رأس الصفحة (اختياري)'
                                    : 'Header Right text (optional)',
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _headerTextCtrl,
                              onChanged: (v) =>
                                  updateFmt(fmt.copyWith(headerText: v)),
                              decoration: InputDecoration(
                                border: const OutlineInputBorder(),
                                isDense: true,
                                labelText: isAr
                                    ? 'نص منتصف رأس الصفحة (اختياري)'
                                    : 'Header Center text (optional)',
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _headerLeftCtrl,
                              onChanged: (v) =>
                                  updateFmt(fmt.copyWith(headerLeftText: v)),
                              decoration: InputDecoration(
                                border: const OutlineInputBorder(),
                                isDense: true,
                                labelText: isAr
                                    ? 'نص يسار رأس الصفحة (اختياري)'
                                    : 'Header Left text (optional)',
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          _buildMiniSlotStatusRow(
                            slots: fmt.buildAvailabilityReport(isAr: isAr).headerSlots,
                            isAr: isAr,
                          ),
                        ],
                      ),
                    ),
                  ),
                  SwitchListTile(
                    title: Text(
                      isAr
                          ? 'نقل الصور والأشكال كما هي من المصدر'
                          : 'Include images/figures from source',
                    ),
                    subtitle: Text(
                      isAr
                          ? 'عند الإيقاف يتم استثناء الصور وتصدير النصوص فقط'
                          : 'When OFF, excludes images and exports text only',
                    ),
                    value: fmt.includeSourceImages,
                    onChanged: (v) =>
                        updateFmt(fmt.copyWith(includeSourceImages: v)),
                  ),
                  SwitchListTile(
                    title: Text(
                      isAr
                          ? 'تمييز العناوين بلون مختلف وتحتها خط'
                          : 'Colored & underlined headings',
                    ),
                    value: fmt.styleHeadingsColorUnderline,
                    onChanged: (v) => updateFmt(
                      fmt.copyWith(styleHeadingsColorUnderline: v),
                    ),
                  ),
                  if (fmt.styleHeadingsColorUnderline)
                    ListTile(
                      title: Text(
                        isAr ? 'لون العناوين' : 'Headings Color',
                        style: const TextStyle(fontSize: 13),
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: ExportFormattingOptions.headingColorPalette
                              .map((hex) {
                            final colorVal =
                                Color(int.parse('0xFF$hex'));
                            final selected =
                                fmt.headingColorHex.toUpperCase() ==
                                    hex.toUpperCase();
                            return GestureDetector(
                              onTap: () => updateFmt(
                                fmt.copyWith(headingColorHex: hex),
                              ),
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: colorVal,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: selected
                                        ? Colors.white
                                        : Colors.black26,
                                    width: selected ? 3 : 1,
                                  ),
                                  boxShadow: selected
                                      ? [
                                          BoxShadow(
                                            color: colorVal.withOpacity(0.55),
                                            blurRadius: 8,
                                          ),
                                        ]
                                      : null,
                                ),
                                child: selected
                                    ? const Icon(
                                        Icons.check,
                                        color: Colors.white,
                                        size: 16,
                                      )
                                    : null,
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                    child: TextField(
                      controller: _watermarkCtrl,
                      onChanged: (v) =>
                          updateFmt(fmt.copyWith(watermarkText: v)),
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        isDense: true,
                        prefixIcon: const Icon(Icons.branding_watermark_outlined),
                        labelText: isAr
                            ? 'علامة مائية نصية بالورب على كل صفحة (اختياري)'
                            : 'Diagonal text watermark (optional)',
                        hintText: isAr
                            ? 'مثال: سري / نسخة تجريبية / اسمك…'
                            : 'e.g. CONFIDENTIAL / Draft…',
                      ),
                    ),
                  ),
                  // Custom Logo / Thumbnail Image (Top Right / Center / Left / Watermark)
                  ListTile(
                    title: Text(
                      isAr
                          ? 'لوجو أو صورة مصغّرة للصفحات'
                          : 'Page Logo / Watermark Image',
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              if (fmt.customLogoPath.isNotEmpty &&
                                  File(fmt.customLogoPath).existsSync()) ...[
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.file(
                                    File(fmt.customLogoPath),
                                    width: 44,
                                    height: 44,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                                const SizedBox(width: 10),
                              ],
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () async {
                                    final picked = await ImagePicker()
                                        .pickImage(source: ImageSource.gallery);
                                    if (picked == null) return;
                                    final docsDir =
                                        await getApplicationDocumentsDirectory();
                                    final dest = File(
                                      '${docsDir.path}/u3_custom_logo_${DateTime.now().millisecondsSinceEpoch}.png',
                                    );
                                    await File(picked.path).copy(dest.path);
                                    final nextPlacement =
                                        fmt.customLogoPlacement ==
                                                CustomLogoPlacement.none
                                            ? CustomLogoPlacement.topRight
                                            : fmt.customLogoPlacement;
                                    updateFmt(
                                      fmt.copyWith(
                                        customLogoPath: dest.path,
                                        customLogoPlacement: nextPlacement,
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                                  label: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      isAr ? 'اختيار لوجو / صورة' : 'Pick Logo / Image',
                                    ),
                                  ),
                                ),
                              ),
                              if (fmt.customLogoPath.isNotEmpty) ...[
                                const SizedBox(width: 6),
                                IconButton(
                                  tooltip: isAr ? 'حذف اللوجو' : 'Remove logo',
                                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                  onPressed: () => updateFmt(
                                    fmt.copyWith(
                                      customLogoPath: '',
                                      customLogoPlacement: CustomLogoPlacement.none,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (fmt.customLogoPath.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                ChoiceChip(
                                  label: Text(isAr ? 'أعلى يمين' : 'Top Right', style: const TextStyle(fontSize: 11.5)),
                                  selected: fmt.customLogoPlacement == CustomLogoPlacement.topRight,
                                  onSelected: (_) => updateFmt(
                                    fmt.copyWith(customLogoPlacement: CustomLogoPlacement.topRight),
                                  ),
                                ),
                                ChoiceChip(
                                  label: Text(isAr ? 'أعلى منتصف' : 'Top Center', style: const TextStyle(fontSize: 11.5)),
                                  selected: fmt.customLogoPlacement == CustomLogoPlacement.topCenter,
                                  onSelected: (_) => updateFmt(
                                    fmt.copyWith(customLogoPlacement: CustomLogoPlacement.topCenter),
                                  ),
                                ),
                                ChoiceChip(
                                  label: Text(isAr ? 'أعلى يسار' : 'Top Left', style: const TextStyle(fontSize: 11.5)),
                                  selected: fmt.customLogoPlacement == CustomLogoPlacement.topLeft,
                                  onSelected: (_) => updateFmt(
                                    fmt.copyWith(customLogoPlacement: CustomLogoPlacement.topLeft),
                                  ),
                                ),
                                ChoiceChip(
                                  label: Text(isAr ? 'كعلامة مائية' : 'As Watermark', style: const TextStyle(fontSize: 11.5)),
                                  selected: fmt.customLogoPlacement == CustomLogoPlacement.watermark,
                                  onSelected: (_) => updateFmt(
                                    fmt.copyWith(customLogoPlacement: CustomLogoPlacement.watermark),
                                  ),
                                ),
                              ],
                            ),
                            if (fmt.customLogoPlacement != CustomLogoPlacement.none &&
                                fmt.customLogoPlacement != CustomLogoPlacement.watermark) ...[
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      isAr
                                          ? 'حجم اللوجو: ${fmt.headerLogoSizeMm.round()} مم'
                                          : 'Logo Height: ${fmt.headerLogoSizeMm.round()} mm',
                                      style: const TextStyle(fontSize: 12.5),
                                    ),
                                  ),
                                  if (fmt.customLogoPlacement == CustomLogoPlacement.topCenter)
                                    Text(
                                      isAr ? '(حتى 45 مم)' : '(up to 45 mm)',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Theme.of(context).colorScheme.primary,
                                      ),
                                    ),
                                ],
                              ),
                              Slider(
                                min: 10,
                                max: fmt.customLogoPlacement == CustomLogoPlacement.topCenter
                                    ? 45
                                    : 18,
                                divisions: fmt.customLogoPlacement == CustomLogoPlacement.topCenter
                                    ? 35
                                    : 8,
                                value: fmt.headerLogoSizeMm.clamp(
                                  10,
                                  fmt.customLogoPlacement == CustomLogoPlacement.topCenter
                                      ? 45
                                      : 18,
                                ),
                                label: '${fmt.headerLogoSizeMm.round()} mm',
                                onChanged: (v) =>
                                    updateFmt(fmt.copyWith(headerLogoSizeMm: v)),
                              ),
                              if (fmt.customLogoPlacement == CustomLogoPlacement.topCenter)
                                SwitchListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    isAr
                                        ? 'السماح بتجاوز اللوجو لأسفل مساحة رأس الصفحة'
                                        : 'Allow logo to extend below header area',
                                    style: const TextStyle(fontSize: 12.5),
                                  ),
                                  subtitle: Text(
                                    isAr
                                        ? 'متاح لأن اللوجو في منتصف الصفحة'
                                        : 'Available because logo is centered',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  value: fmt.allowHeaderLogoOverflow,
                                  onChanged: (v) => updateFmt(
                                    fmt.copyWith(allowHeaderLogoOverflow: v),
                                  ),
                                )
                              else
                                Text(
                                  isAr
                                      ? 'ℹ️ تجاوز حجم اللوجو لأسفل رأس الصفحة متاح فقط عند اختيار "أعلى منتصف".'
                                      : 'ℹ️ Extending logo below header is only available in Top Center.',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.orange.shade800,
                                  ),
                                ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),
                  SwitchListTile(
                    title: Text(
                      isAr
                          ? 'ترقيم الصفحات تلقائياً (إن لم تكن مرقّمة)'
                          : 'Auto page numbering (if unnumbered)',
                    ),
                    value: fmt.autoNumberPages,
                    onChanged: (v) =>
                        updateFmt(fmt.copyWith(autoNumberPages: v)),
                  ),
                  if (fmt.autoNumberPages)
                    _buildSlotSelector(
                      title: isAr ? 'موضع رقم الصفحة' : 'Page Number Position',
                      value: fmt.pageNumberAlignment,
                      isAr: isAr,
                      onChanged: (s) =>
                          updateFmt(fmt.copyWith(pageNumberAlignment: s)),
                    ),
                  ListTile(
                    title: Text(
                      isAr
                          ? 'تنسيق الفقرات (ترقيم / نقاط)'
                          : 'Paragraph numbering / bullets',
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: SegmentedButton<ParagraphListStyle>(
                        segments: [
                          ButtonSegment(
                            value: ParagraphListStyle.none,
                            label: Text(isAr ? 'بدون' : 'None'),
                          ),
                          ButtonSegment(
                            value: ParagraphListStyle.numbered,
                            label: Text(isAr ? 'ترقيم 1.2' : 'Numbered'),
                          ),
                          ButtonSegment(
                            value: ParagraphListStyle.bullets,
                            label: Text(isAr ? 'نقاط •' : 'Bullets'),
                          ),
                        ],
                        selected: {fmt.paragraphListStyle},
                        onSelectionChanged: (s) => updateFmt(
                          fmt.copyWith(paragraphListStyle: s.first),
                        ),
                      ),
                    ),
                  ),
                  SwitchListTile(
                    title: Text(
                      isAr ? 'إضافة إطار حول كل صفحة' : 'Add page border frame',
                    ),
                    value: fmt.addPageBorder,
                    onChanged: (v) => updateFmt(fmt.copyWith(addPageBorder: v)),
                  ),
                  if (fmt.addPageBorder)
                    ListTile(
                      title: Text(
                        isAr ? 'لون إطار الصفحة' : 'Page Border Color',
                        style: const TextStyle(fontSize: 13),
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: ExportFormattingOptions.headingColorPalette
                              .map((hex) {
                            final colorVal = Color(int.parse('0xFF$hex'));
                            final selected =
                                fmt.pageBorderColorHex.toUpperCase() ==
                                    hex.toUpperCase();
                            return GestureDetector(
                              onTap: () => updateFmt(
                                fmt.copyWith(pageBorderColorHex: hex),
                              ),
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: colorVal,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: selected
                                        ? Colors.white
                                        : Colors.black26,
                                    width: selected ? 3 : 1,
                                  ),
                                ),
                                child: selected
                                    ? const Icon(
                                        Icons.check,
                                        color: Colors.white,
                                        size: 16,
                                      )
                                    : null,
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  _buildSlotSelector(
                    title: isAr
                        ? 'موضع تذييل الصفحة'
                        : 'Footer Position (Default: Left)',
                    value: fmt.footerAlignment,
                    isAr: isAr,
                    onChanged: (s) =>
                        updateFmt(fmt.copyWith(footerAlignment: s)),
                  ),
                  SwitchListTile(
                    title: Text(
                      isAr
                          ? 'إضافة التاريخ والوقت في رأس الصفحة (أعلى اليسار)'
                          : 'Include date & time in page header (top-left)',
                      style: const TextStyle(fontSize: 13.5),
                    ),
                    value: fmt.includeDateTimeFooter,
                    onChanged: (v) =>
                        updateFmt(fmt.copyWith(includeDateTimeFooter: v)),
                  ),
                  if (fmt.includeDateTimeFooter)
                    _buildSlotSelector(
                      title: isAr
                          ? 'موضع التاريخ والوقت في رأس الصفحة'
                          : 'Header Date & Time Position',
                      value: fmt.dateTimeAlignment,
                      isAr: isAr,
                      onChanged: (s) =>
                          updateFmt(fmt.copyWith(dateTimeAlignment: s)),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                      isAr
                          ? 'تخصيص تذييل الصفحة (Footer — يمين / منتصف / يسار)'
                          : 'Footer Customization (Right / Center / Left)',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                    child: Column(
                      children: [
                        TextField(
                          controller: _footerRightCtrl,
                          onChanged: (v) =>
                              updateFmt(fmt.copyWith(footerRightText: v)),
                          decoration: InputDecoration(
                            border: const OutlineInputBorder(),
                            isDense: true,
                            labelText: isAr
                                ? 'نص يمين تذييل الصفحة (اختياري)'
                                : 'Footer Right text (optional)',
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _footerCenterCtrl,
                          onChanged: (v) =>
                              updateFmt(fmt.copyWith(footerCenterText: v)),
                          decoration: InputDecoration(
                            border: const OutlineInputBorder(),
                            isDense: true,
                            labelText: isAr
                                ? 'نص منتصف تذييل الصفحة (اختياري)'
                                : 'Footer Center text (optional)',
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _footerLeftCtrl,
                          onChanged: (v) =>
                              updateFmt(fmt.copyWith(footerLeftText: v)),
                          decoration: InputDecoration(
                            border: const OutlineInputBorder(),
                            isDense: true,
                            labelText: isAr
                                ? 'نص يسار تذييل الصفحة (اختياري)'
                                : 'Footer Left text (optional)',
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                    child: TextField(
                      controller: _footerWebsiteCtrl,
                      keyboardType: TextInputType.url,
                      onChanged: (v) =>
                          updateFmt(fmt.copyWith(customFooterWebsite: v)),
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        isDense: true,
                        prefixIcon: const Icon(Icons.language_outlined),
                        labelText: isAr
                            ? 'موقع إلكتروني في تذييل الصفحة (اختياري)'
                            : 'Website URL in footer (optional)',
                        hintText: 'https://example.com',
                      ),
                    ),
                  ),
                  if (fmt.hasCustomFooterWebsite)
                    _buildSlotSelector(
                      title: isAr
                          ? 'موضع الموقع الإلكتروني في تذييل الصفحة'
                          : 'Footer Website Position',
                      value: fmt.footerWebsiteAlignment,
                      isAr: isAr,
                      onChanged: (s) =>
                          updateFmt(fmt.copyWith(footerWebsiteAlignment: s)),
                    ),
                  // Footer QR Code (Custom Image or Auto-generated from Website)
                  ListTile(
                    title: Text(
                      isAr
                          ? 'صورة QR Code في تذييل الصفحة'
                          : 'Footer QR Code Image',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              if (fmt.footerQrImagePath.isNotEmpty &&
                                  File(fmt.footerQrImagePath).existsSync()) ...[
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.file(
                                    File(fmt.footerQrImagePath),
                                    width: 44,
                                    height: 44,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                                const SizedBox(width: 10),
                              ],
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () async {
                                    final picked = await ImagePicker()
                                        .pickImage(source: ImageSource.gallery);
                                    if (picked == null) return;
                                    final docsDir =
                                        await getApplicationDocumentsDirectory();
                                    final dest = File(
                                      '${docsDir.path}/u3_footer_qr_${DateTime.now().millisecondsSinceEpoch}.png',
                                    );
                                    await File(picked.path).copy(dest.path);
                                    updateFmt(
                                      fmt.copyWith(
                                        footerQrImagePath: dest.path,
                                        includeFooterQrCode: true,
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.qr_code_2_outlined, size: 18),
                                  label: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      isAr
                                          ? 'اختيار صورة QR Code جاهزة'
                                          : 'Pick QR Code Image',
                                    ),
                                  ),
                                ),
                              ),
                              if (fmt.footerQrImagePath.isNotEmpty) ...[
                                const SizedBox(width: 6),
                                IconButton(
                                  tooltip: isAr ? 'حذف صورة QR' : 'Remove QR image',
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    color: Colors.redAccent,
                                  ),
                                  onPressed: () => updateFmt(
                                    fmt.copyWith(footerQrImagePath: ''),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  SwitchListTile(
                    title: Text(
                      isAr
                          ? 'توليد QR Code تلقائياً من الموقع الإلكتروني'
                          : 'Auto-generate QR Code from website URL',
                      style: const TextStyle(fontSize: 13.5),
                    ),
                    subtitle: Text(
                      isAr
                          ? 'يُستخدم عند عدم اختيار صورة QR جاهزة'
                          : 'Used when no custom QR image is picked',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    value: fmt.includeFooterQrCode,
                    onChanged: (v) =>
                        updateFmt(fmt.copyWith(includeFooterQrCode: v)),
                  ),
                  if (fmt.hasFooterQrCode || fmt.includeFooterQrCode) ...[
                    _buildSlotSelector(
                      title: isAr
                          ? 'موضع الـ QR Code في تذييل الصفحة (الافتراضي: يمين)'
                          : 'Footer QR Code Position (Default: Right)',
                      value: fmt.footerQrAlignment,
                      isAr: isAr,
                      onChanged: (s) =>
                          updateFmt(fmt.copyWith(footerQrAlignment: s)),
                    ),
                    ListTile(
                      title: Text(
                        isAr
                            ? 'حجم الـ QR Code: ${fmt.footerQrSizeMm.round()} مم'
                            : 'QR Code Size: ${fmt.footerQrSizeMm.round()} mm',
                        style: const TextStyle(fontSize: 13),
                      ),
                      subtitle: Slider(
                        min: 10,
                        max: 28,
                        divisions: 18,
                        value: fmt.footerQrSizeMm.clamp(10, 28),
                        label: '${fmt.footerQrSizeMm.round()} mm',
                        onChanged: (v) =>
                            updateFmt(fmt.copyWith(footerQrSizeMm: v)),
                      ),
                    ),
                    SwitchListTile(
                      title: Text(
                        isAr
                            ? 'السماح بتجاوز الـ QR لأعلى مساحة تذييل الصفحة'
                            : 'Allow QR Code to extend above footer',
                        style: const TextStyle(fontSize: 13),
                      ),
                      subtitle: Text(
                        isAr
                            ? 'يتجاوز للأعلى تلقائياً طالما لا يوجد تداخل مع النص (ويتقلص في الصفحات المزدحمة)'
                            : 'Extends upward cleanly when space permits (auto-fits on dense pages)',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      value: fmt.allowFooterQrOverflow,
                      onChanged: (v) =>
                          updateFmt(fmt.copyWith(allowFooterQrOverflow: v)),
                    ),
                  ],
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                    child: _buildMiniSlotStatusRow(
                      slots: fmt.buildAvailabilityReport(isAr: isAr).footerSlots,
                      isAr: isAr,
                    ),
                  ),
                  const Divider(height: 18),
                  // Custom Cover Page (صفحة البداية / غلاف مخصص)
                  SwitchListTile(
                    title: Text(
                      isAr
                          ? 'صفحة بداية للملف / المذكرة (غلاف مخصص)'
                          : 'Custom Cover / Starting Page',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      isAr
                          ? 'إدراج صفحة غلاف في بداية ملف Word و PDF مع إمكانية وضع صورة بحجم كامل الصفحة'
                          : 'Prepend a custom cover page to exported Word & PDF files',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    value: fmt.includeCoverPage,
                    onChanged: (v) =>
                        updateFmt(fmt.copyWith(includeCoverPage: v)),
                  ),
                  if (fmt.includeCoverPage) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              if (fmt.coverImagePath.isNotEmpty &&
                                  File(fmt.coverImagePath).existsSync()) ...[
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.file(
                                    File(fmt.coverImagePath),
                                    width: 48,
                                    height: 64,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                                const SizedBox(width: 10),
                              ],
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () async {
                                    final picked = await ImagePicker()
                                        .pickImage(source: ImageSource.gallery);
                                    if (picked == null) return;
                                    final docsDir =
                                        await getApplicationDocumentsDirectory();
                                    final dest = File(
                                      '${docsDir.path}/u3_cover_page_${DateTime.now().millisecondsSinceEpoch}.png',
                                    );
                                    await File(picked.path).copy(dest.path);
                                    updateFmt(
                                      fmt.copyWith(coverImagePath: dest.path),
                                    );
                                  },
                                  icon: const Icon(Icons.menu_book_outlined, size: 18),
                                  label: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      isAr
                                          ? 'اختيار صورة الغلاف'
                                          : 'Pick Cover Image',
                                    ),
                                  ),
                                ),
                              ),
                              if (fmt.coverImagePath.isNotEmpty) ...[
                                const SizedBox(width: 6),
                                IconButton(
                                  tooltip: isAr ? 'حذف صورة الغلاف' : 'Remove cover image',
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    color: Colors.redAccent,
                                  ),
                                  onPressed: () => updateFmt(
                                    fmt.copyWith(coverImagePath: ''),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (fmt.coverImagePath.isNotEmpty)
                            SwitchListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                isAr
                                    ? 'صورة بحجم كامل الصفحة (ملء الصفحة بالكامل)'
                                    : 'Full-page cover image (edge-to-edge)',
                                style: const TextStyle(fontSize: 13),
                              ),
                              value: fmt.coverImageFullPage,
                              onChanged: (v) => updateFmt(
                                fmt.copyWith(coverImageFullPage: v),
                              ),
                            ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _coverTitleCtrl,
                            onChanged: (v) =>
                                updateFmt(fmt.copyWith(coverTitle: v)),
                            decoration: InputDecoration(
                              border: const OutlineInputBorder(),
                              isDense: true,
                              labelText: isAr
                                  ? 'عنوان صفحة الغلاف (اختياري)'
                                  : 'Cover Page Title (optional)',
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _coverSubtitleCtrl,
                            onChanged: (v) =>
                                updateFmt(fmt.copyWith(coverSubtitle: v)),
                            decoration: InputDecoration(
                              border: const OutlineInputBorder(),
                              isDense: true,
                              labelText: isAr
                                  ? 'عنوان فرعي / اسم المؤلف أو المادة (اختياري)'
                                  : 'Cover Subtitle / Author (optional)',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),

            // AI Cloud Settings (Gemini / Firebase) — expanded by default when key is missing
            GlassContainer(
              borderRadius: 20,
              child: ExpansionTile(
                initiallyExpanded: _geminiKeyCtrl.text.trim().isEmpty,
                leading: Icon(
                  _geminiKeyCtrl.text.trim().isNotEmpty
                      ? Icons.cloud_done_outlined
                      : Icons.key_outlined,
                  color: _geminiKeyCtrl.text.trim().isNotEmpty
                      ? Colors.green
                      : Colors.orange,
                ),
                title: Text(
                  isAr
                      ? 'مفتاح وإعدادات الذكاء الاصطناعي (Gemini)'
                      : 'AI Engine Settings (Gemini)',
                ),
                subtitle: Text(
                  _geminiKeyCtrl.text.trim().isNotEmpty
                      ? (isAr
                          ? '🟢 محرك Gemini مفعّل وجاهز'
                          : '🟢 Gemini OCR engine ACTIVE')
                      : (isAr
                          ? '🟠 مطلوب إدخال مفتاح Gemini API لتشغيل التحويل'
                          : '🟠 Gemini API key required to run OCR'),
                ),
                childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                children: [
                  TextField(
                    controller: _geminiKeyCtrl,
                    obscureText: true,
                    onChanged: (val) {
                      // Auto-save immediately so key is never lost if user taps Back!
                      _storage.writeGeminiApiKey(val);
                      setState(() {});
                    },
                    decoration: InputDecoration(
                      labelText: l10n.geminiApiKey,
                      hintText: 'AIzaSy...',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (_keyStatusMsg != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _keyStatusMsg!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _keyStatusOk ? Colors.green : Colors.redAccent,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _saveKeys,
                          icon: const Icon(Icons.save_outlined, size: 18),
                          label: Text(l10n.save),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _testingKey ? null : _testGeminiKey,
                          icon: _testingKey
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.wifi_tethering, size: 18),
                          label: Text(isAr ? 'اختبار المفتاح' : 'Test Key'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _modelCtrl,
                    onChanged: (val) => _storage.writeGeminiModel(val),
                    decoration: InputDecoration(
                      labelText: l10n.primaryModel,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Full App Backup & Restore (formatting + converted/created documents history)
            GlassContainer(
              borderRadius: 20,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.backup_outlined,
                        color: Color(0xFF0EA5E9),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          isAr
                              ? 'النسخة الاحتياطية الكاملة'
                              : 'Full App Backup',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    isAr
                        ? 'تشمل جميع التنسيقات المفضلة والصور المرفقة ومكتبة المناهج وسجل كل الملفات المحوّلة والمصنوعة في ملف واحد (.zip).'
                        : 'Includes formatting presets, attached images, curriculum library, and all converted/created documents in a single .zip file.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _backingUp ? null : _createFullBackup,
                          icon: const Icon(Icons.save_alt_rounded, size: 18),
                          label: Text(isAr ? 'حفظ نسخة' : 'Backup'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _backingUp ? null : _restoreFullBackup,
                          icon: const Icon(Icons.restore_rounded, size: 18),
                          label: Text(isAr ? 'استعادة' : 'Restore'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Dedicated standalone Dark-Blue "About App" card — ALWAYS OPEN (not collapsed)
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF0A2240), Color(0xFF103766)],
                ),
                border: Border.all(
                  color: const Color(0xFF38BDF8).withOpacity(0.45),
                  width: 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF0A2240).withOpacity(0.35),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.info_outline_rounded,
                        color: Color(0xFF38BDF8),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        isAr ? 'عن التطبيق' : 'About App',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    isAr
                        ? 'تطبيق U3 لتحويل الصور النصية وملفات PDF (عربي وإنجليزي) إلى ملفات Word و PDF وصور منسّقة وقابلة للتعديل بدقة عالية.'
                        : 'U3 Degitizer converts Arabic & English paper photos and PDFs into formatted, editable Word, PDF, and Image documents.',
                    style: const TextStyle(
                      color: Color(0xFFE2E8F0),
                      fontSize: 12.5,
                      height: 1.55,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFF38BDF8).withOpacity(0.3),
                      ),
                    ),
                    child: Text(
                      isAr
                          ? 'برجاء ارسال تعديلاتك للتطبيق التجريبى للمطور على الايميل المكتوب'
                          : 'Please send your feedback and edits for this beta app to the developer email below.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFFFDE68A),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Divider(color: Colors.white24, height: 22),
                  Row(
                    children: [
                      const Icon(
                        Icons.person_outline,
                        color: Colors.white70,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        isAr ? 'المطور:' : 'Developer:',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        isAr ? 'يسرى عبدالنعيم' : 'Yousry Abdelnaeem',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Icon(
                        Icons.email_outlined,
                        color: Colors.white70,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        isAr ? 'الإيميل:' : 'Email:',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                      const Spacer(),
                      const SelectableText(
                        'u3mnaiem@gmail.com',
                        style: TextStyle(
                          color: Color(0xFF7DD3FC),
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFF38BDF8)),
                    ),
                    onPressed: () async {
                      await Clipboard.setData(
                        const ClipboardData(text: 'u3mnaiem@gmail.com'),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            isAr
                                ? 'تم نسخ الإيميل: u3mnaiem@gmail.com'
                                : 'Copied email: u3mnaiem@gmail.com',
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.copy_outlined, size: 16),
                    label: Text(
                      isAr ? 'نسخ إيميل المطور' : 'Copy Developer Email',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMiniSlotStatusRow({
    required Map<HorizontalSlot, List<String>> slots,
    required bool isAr,
  }) {
    String label(HorizontalSlot s) => switch (s) {
          HorizontalSlot.right => isAr ? 'يمين' : 'Right',
          HorizontalSlot.center => isAr ? 'منتصف' : 'Center',
          HorizontalSlot.left => isAr ? 'يسار' : 'Left',
        };
    return Row(
      children: [
        HorizontalSlot.right,
        HorizontalSlot.center,
        HorizontalSlot.left,
      ].map((s) {
        final items = slots[s] ?? const [];
        final isEmpty = items.isEmpty;
        return Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 2),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: isEmpty
                  ? Colors.green.withOpacity(0.10)
                  : Colors.blue.withOpacity(0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isEmpty
                    ? Colors.green.withOpacity(0.35)
                    : Colors.blue.withOpacity(0.35),
              ),
            ),
            child: Text(
              '${label(s)}: ${isEmpty ? (isAr ? 'متاح' : 'Free') : items.join(' + ')}',
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: isEmpty ? Colors.green.shade700 : null,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Future<void> _createFullBackup() async {
    if (_backingUp) return;
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    setState(() => _backingUp = true);
    try {
      final db = ref.read(appDatabaseProvider);
      final prefs = ref.read(appPreferencesProvider);
      final zipFile = await FullBackupService().createBackupZip(
        database: db,
        preferences: prefs,
      );
      final bytes = await zipFile.readAsBytes();
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle:
            isAr ? 'حفظ النسخة الاحتياطية الكاملة' : 'Save full backup',
        fileName:
            'nova_degitizer_backup_${DateTime.now().millisecondsSinceEpoch}.zip',
        bytes: bytes,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            savedPath != null
                ? (isAr
                    ? 'تم حفظ النسخة الاحتياطية بنجاح: $savedPath'
                    : 'Backup saved: $savedPath')
                : (isAr
                    ? 'تم حفظ نسخة احتياطية داخل ملفات التطبيق.'
                    : 'Backup saved inside app storage.'),
          ),
          action: SnackBarAction(
            label: isAr ? 'مشاركة' : 'Share',
            onPressed: () => Share.shareXFiles([XFile(zipFile.path)]),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr ? 'تعذر إنشاء النسخة الاحتياطية: $e' : 'Backup failed: $e',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _backingUp = false);
    }
  }

  Future<void> _restoreFullBackup() async {
    if (_backingUp) return;
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: true,
        allowMultiple: false,
      );
      if (picked == null || picked.files.isEmpty) return;
      final file = picked.files.single;
      final bytes = file.bytes ??
          (file.path != null && File(file.path!).existsSync()
              ? await File(file.path!).readAsBytes()
              : null);
      if (bytes == null || bytes.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isAr ? 'تعذر قراءة ملف النسخة الاحتياطية.' : 'Cannot read backup.',
            ),
          ),
        );
        return;
      }

      setState(() => _backingUp = true);
      final db = ref.read(appDatabaseProvider);
      final result = await FullBackupService().restoreFromZipBytes(
        zipBytes: bytes,
        database: db,
      );
      if (result.restoredPreferences != null) {
        await ref
            .read(appPreferencesProvider.notifier)
            .update(result.restoredPreferences!);
        _syncControllersFromFormatting(result.restoredPreferences!.formatting);
      }
      ref.invalidate(documentsListProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr
                ? 'تمت الاستعادة بنجاح: ${result.restoredDocuments} مستند (${result.restoredPages} صفحة) وكافة التنسيقات.'
                : 'Restored ${result.restoredDocuments} doc(s), ${result.restoredPages} page(s), and formatting.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr
                ? 'تعذرت استعادة النسخة الاحتياطية: $e'
                : 'Restore failed: $e',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _backingUp = false);
    }
  }

  Widget _buildSlotSelector({
    required String title,
    required HorizontalSlot value,
    required bool isAr,
    required ValueChanged<HorizontalSlot> onChanged,
  }) {
    return ListTile(
      title: Text(title, style: const TextStyle(fontSize: 13)),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: SegmentedButton<HorizontalSlot>(
          segments: [
            ButtonSegment(
              value: HorizontalSlot.right,
              label: Text(isAr ? 'يمين' : 'Right'),
            ),
            ButtonSegment(
              value: HorizontalSlot.center,
              label: Text(isAr ? 'منتصف' : 'Center'),
            ),
            ButtonSegment(
              value: HorizontalSlot.left,
              label: Text(isAr ? 'يسار' : 'Left'),
            ),
          ],
          selected: {value},
          onSelectionChanged: (s) => onChanged(s.first),
        ),
      ),
    );
  }
}

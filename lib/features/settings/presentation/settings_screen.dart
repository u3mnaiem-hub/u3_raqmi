import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/security/secure_key_storage.dart';
import '../../../l10n/app_localizations.dart';
import '../../export/domain/export_options.dart';

final appLocaleProvider = StateProvider<Locale>((ref) => const Locale('ar'));
final appThemeModeProvider = StateProvider<ThemeMode>((ref) => ThemeMode.system);
final highAccuracyModeProvider = StateProvider<bool>((ref) => false);
final preserveLineBreaksProvider = StateProvider<bool>((ref) => true);
final exportFormattingProvider = StateProvider<ExportFormattingOptions>(
  (ref) => const ExportFormattingOptions(),
);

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
  final _modelCtrl =
      TextEditingController(text: AppConstants.defaultGeminiModel);

  @override
  void initState() {
    super.initState();
    _headerTextCtrl.text = ref.read(exportFormattingProvider).headerText;
    _load();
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم الحفظ بأمان')),
      );
    }
  }

  @override
  void dispose() {
    _geminiKeyCtrl.dispose();
    _visionKeyCtrl.dispose();
    _backendUrlCtrl.dispose();
    _headerTextCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = ref.watch(appLocaleProvider);
    final isAr = locale.languageCode == 'ar';
    final themeMode = ref.watch(appThemeModeProvider);
    final highAcc = ref.watch(highAccuracyModeProvider);
    final preserveBreaks = ref.watch(preserveLineBreaksProvider);
    final fmt = ref.watch(exportFormattingProvider);

    void updateFmt(ExportFormattingOptions next) {
      ref.read(exportFormattingProvider.notifier).state = next;
    }

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settings)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            title: Text(l10n.language),
            trailing: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'ar', label: Text('العربية')),
                ButtonSegment(value: 'en', label: Text('English')),
              ],
              selected: {locale.languageCode},
              onSelectionChanged: (s) =>
                  ref.read(appLocaleProvider.notifier).state = Locale(s.first),
            ),
          ),
          ListTile(
            title: Text(l10n.themeMode),
            trailing: SegmentedButton<ThemeMode>(
              segments: [
                ButtonSegment(
                  value: ThemeMode.light,
                  icon: const Icon(Icons.light_mode_outlined),
                  label: Text(isAr ? 'نهاري' : 'Light'),
                ),
                ButtonSegment(
                  value: ThemeMode.dark,
                  icon: const Icon(Icons.dark_mode_outlined),
                  label: Text(isAr ? 'ليلي' : 'Dark'),
                ),
              ],
              selected: {
                themeMode == ThemeMode.dark ? ThemeMode.dark : ThemeMode.light,
              },
              onSelectionChanged: (s) =>
                  ref.read(appThemeModeProvider.notifier).state = s.first,
            ),
          ),
          SwitchListTile(
            title: Text(l10n.preserveLineBreaks),
            value: preserveBreaks,
            onChanged: (v) =>
                ref.read(preserveLineBreaksProvider.notifier).state = v,
          ),

          const Divider(height: 28),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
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
                    label: Text(isAr ? 'تنسيق الصفحة الأصلية' : 'Original'),
                  ),
                ],
                selected: {fmt.smartReflowLayout},
                onSelectionChanged: (s) =>
                    updateFmt(fmt.copyWith(smartReflowLayout: s.first)),
              ),
            ),
          ),
          ListTile(
            title: Text(isAr ? 'حجم الورق (الافتراضي A4)' : 'Paper Size (default A4)'),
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
                  ? 'ارتفاع التذييل (Footer): ${fmt.footerHeightMm.round()} مم'
                  : 'Footer Height: ${fmt.footerHeightMm.round()} mm',
            ),
            subtitle: Slider(
              min: 5,
              max: 30,
              divisions: 25,
              value: fmt.footerHeightMm.clamp(5, 30),
              label: '${fmt.footerHeightMm.round()} mm',
              onChanged: (v) => updateFmt(fmt.copyWith(footerHeightMm: v)),
            ),
          ),
          ListTile(
            title: Text(isAr ? 'رأس الصفحة (Header)' : 'Page Header'),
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
                      controller: _headerTextCtrl,
                      onChanged: (v) => updateFmt(fmt.copyWith(headerText: v)),
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        labelText: isAr ? 'نص رأس الصفحة (Header)' : 'Header text',
                      ),
                    ),
                  ],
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
            onChanged: (v) => updateFmt(fmt.copyWith(includeSourceImages: v)),
          ),
          SwitchListTile(
            title: Text(
              isAr
                  ? 'تمييز العناوين بلون مختلف وتحتها خط'
                  : 'Colored & underlined headings',
            ),
            value: fmt.styleHeadingsColorUnderline,
            onChanged: (v) =>
                updateFmt(fmt.copyWith(styleHeadingsColorUnderline: v)),
          ),
          SwitchListTile(
            title: Text(
              isAr
                  ? 'ترقيم الصفحات تلقائياً (إن لم تكن مرقّمة)'
                  : 'Auto page numbering (if unnumbered)',
            ),
            value: fmt.autoNumberPages,
            onChanged: (v) => updateFmt(fmt.copyWith(autoNumberPages: v)),
          ),
          ListTile(
            title: Text(
              isAr ? 'تنسيق الفقرات (ترقيم / نقاط)' : 'Paragraph numbering / bullets',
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
                onSelectionChanged: (s) =>
                    updateFmt(fmt.copyWith(paragraphListStyle: s.first)),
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
          SwitchListTile(
            title: Text(
              isAr
                  ? 'إضافة التاريخ والوقت في التذييل (Footer)'
                  : 'Include date & time in footer',
            ),
            value: fmt.includeDateTimeFooter,
            onChanged: (v) => updateFmt(fmt.copyWith(includeDateTimeFooter: v)),
          ),
          ListTile(
            leading: const Icon(Icons.lock_outline, size: 20),
            title: Text(
              isAr ? 'تذييل الصفحة الإجباري' : 'Mandatory page footer',
            ),
            subtitle: const Text(ExportFormattingOptions.mandatoryFooterText),
            trailing: Chip(
              label: Text(isAr ? 'إجباري' : 'Always ON'),
            ),
          ),

          const Divider(height: 28),
          ExpansionTile(
            leading: const Icon(Icons.tune_outlined),
            title: Text(
              isAr
                  ? 'إعدادات الذكاء الاصطناعي (Gemini / Firebase)'
                  : 'AI Cloud Settings (Gemini / Firebase)',
            ),
            childrenPadding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
            children: [
              SwitchListTile(
                title: Text(l10n.highAccuracyMode),
                subtitle: Text(l10n.highAccuracyModeDesc),
                value: highAcc,
                onChanged: (v) =>
                    ref.read(highAccuracyModeProvider.notifier).state = v,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _geminiKeyCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: l10n.geminiApiKey,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _modelCtrl,
                decoration: InputDecoration(
                  labelText: l10n.primaryModel,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _backendUrlCtrl,
                decoration: InputDecoration(
                  labelText: l10n.backendUrl,
                  hintText: 'https://us-central1-your-project.cloudfunctions.net',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _visionKeyCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: l10n.visionApiKey,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _saveKeys,
                  child: Text(l10n.save),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

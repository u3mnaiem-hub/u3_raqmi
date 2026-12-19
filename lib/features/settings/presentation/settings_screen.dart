import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/security/secure_key_storage.dart';
import '../../../l10n/app_localizations.dart';

final appLocaleProvider = StateProvider<Locale>((ref) => const Locale('ar'));
final appThemeModeProvider = StateProvider<ThemeMode>((ref) => ThemeMode.system);
final highAccuracyModeProvider = StateProvider<bool>((ref) => false);
final preserveLineBreaksProvider = StateProvider<bool>((ref) => true);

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
  final _modelCtrl = TextEditingController(text: AppConstants.defaultGeminiModel);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _geminiKeyCtrl.text = await _storage.readGeminiApiKey() ?? '';
    _visionKeyCtrl.text = await _storage.readVisionApiKey() ?? '';
    _backendUrlCtrl.text =
        await _storage.readBackendUrl() ?? AppConstants.defaultBackendBaseUrl;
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
        const SnackBar(content: Text('Saved securely')),
      );
    }
  }

  @override
  void dispose() {
    _geminiKeyCtrl.dispose();
    _visionKeyCtrl.dispose();
    _backendUrlCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = ref.watch(appLocaleProvider);
    final themeMode = ref.watch(appThemeModeProvider);
    final highAcc = ref.watch(highAccuracyModeProvider);
    final preserveBreaks = ref.watch(preserveLineBreaksProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settings)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            title: Text(l10n.highAccuracyMode),
            subtitle: Text(l10n.highAccuracyModeDesc),
            value: highAcc,
            onChanged: (v) => ref.read(highAccuracyModeProvider.notifier).state = v,
          ),
          SwitchListTile(
            title: Text(l10n.preserveLineBreaks),
            value: preserveBreaks,
            onChanged: (v) => ref.read(preserveLineBreaksProvider.notifier).state = v,
          ),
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
                  label: Text(locale.languageCode == 'ar' ? 'نهاري' : 'Light'),
                ),
                ButtonSegment(
                  value: ThemeMode.dark,
                  icon: const Icon(Icons.dark_mode_outlined),
                  label: Text(locale.languageCode == 'ar' ? 'ليلي' : 'Dark'),
                ),
              ],
              selected: {
                themeMode == ThemeMode.dark ? ThemeMode.dark : ThemeMode.light,
              },
              onSelectionChanged: (s) =>
                  ref.read(appThemeModeProvider.notifier).state = s.first,
            ),
          ),
          const Divider(height: 32),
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
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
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
            controller: _visionKeyCtrl,
            obscureText: true,
            decoration: InputDecoration(
              labelText: l10n.visionApiKey,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _saveKeys,
            child: Text(l10n.save),
          ),
        ],
      ),
    );
  }
}

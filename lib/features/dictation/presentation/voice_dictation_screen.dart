import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../../../core/security/secure_key_storage.dart';
import '../../../core/widgets/glass_widgets.dart';
import '../../documents/domain/models/document_models.dart';
import '../../documents/domain/models/layout_models.dart';
import '../../documents/presentation/document_providers.dart';
import '../../ocr/data/gemini_ocr_engine.dart';
import '../../ocr/domain/ocr_engine.dart';
import '../../settings/presentation/settings_screen.dart';

enum _RecordState { idle, recording, paused, ready }

class VoiceDictationScreen extends ConsumerStatefulWidget {
  const VoiceDictationScreen({super.key});

  @override
  ConsumerState<VoiceDictationScreen> createState() =>
      _VoiceDictationScreenState();
}

class _VoiceDictationScreenState extends ConsumerState<VoiceDictationScreen> {
  final AudioRecorder _recorder = AudioRecorder();
  final TextEditingController _titleCtrl = TextEditingController();

  _RecordState _state = _RecordState.idle;
  String? _audioPath;
  String _audioMimeType = 'audio/mp4';
  String _selectedLangMode = 'ar+en';
  bool _isProcessing = false;
  String _progressLabel = '';

  Timer? _timer;
  int _elapsedSeconds = 0;

  @override
  void dispose() {
    _timer?.cancel();
    _titleCtrl.dispose();
    _recorder.dispose();
    super.dispose();
  }

  void _startTimer({bool reset = true}) {
    _timer?.cancel();
    if (reset) _elapsedSeconds = 0;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) {
        _timer?.cancel();
        return;
      }
      setState(() => _elapsedSeconds++);
    });
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  String get _formattedDuration {
    final mins = (_elapsedSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (_elapsedSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  List<String> get _expectedLanguages {
    if (_selectedLangMode == 'ar') return const ['ar'];
    if (_selectedLangMode == 'en') return const ['en'];
    return const ['ar', 'en'];
  }

  String _guessMimeType(String pathOrName) {
    final lower = pathOrName.toLowerCase();
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.wav')) return 'audio/wav';
    if (lower.endsWith('.ogg') || lower.endsWith('.opus')) return 'audio/ogg';
    if (lower.endsWith('.aac')) return 'audio/aac';
    if (lower.endsWith('.flac')) return 'audio/flac';
    if (lower.endsWith('.webm')) return 'audio/webm';
    return 'audio/mp4';
  }

  Future<void> _startRecording() async {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    try {
      final hasPermission = await _recorder.hasPermission();
      if (!hasPermission) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isAr
                  ? 'يرجى السماح بصلاحية الميكروفون لبدء الإملاء الصوتي.'
                  : 'Please grant microphone permission to start dictation.',
            ),
          ),
        );
        return;
      }

      final tempDir = await getTemporaryDirectory();
      final outPath =
          '${tempDir.path}/dictation_${DateTime.now().millisecondsSinceEpoch}.m4a';

      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 64000,
          sampleRate: 16000,
        ),
        path: outPath,
      );

      if (!mounted) return;
      setState(() {
        _audioPath = outPath;
        _audioMimeType = 'audio/mp4';
        _state = _RecordState.recording;
      });
      _startTimer(reset: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr ? 'تعذر بدء التسجيل: $e' : 'Failed to start recording: $e',
          ),
        ),
      );
    }
  }

  Future<void> _pauseRecording() async {
    try {
      await _recorder.pause();
      _stopTimer();
      if (mounted) setState(() => _state = _RecordState.paused);
    } catch (_) {}
  }

  Future<void> _resumeRecording() async {
    try {
      await _recorder.resume();
      _startTimer(reset: false);
      if (mounted) setState(() => _state = _RecordState.recording);
    } catch (_) {}
  }

  Future<void> _stopRecording() async {
    try {
      final path = await _recorder.stop();
      _stopTimer();
      if (!mounted) return;
      if (path != null && File(path).existsSync()) {
        setState(() {
          _audioPath = path;
          _state = _RecordState.ready;
        });
      } else if (_audioPath != null && File(_audioPath!).existsSync()) {
        setState(() => _state = _RecordState.ready);
      } else {
        setState(() => _state = _RecordState.idle);
      }
    } catch (e) {
      _stopTimer();
      if (!mounted) return;
      setState(() => _state = _RecordState.idle);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }

  Future<void> _discardRecording() async {
    if (_state == _RecordState.recording || _state == _RecordState.paused) {
      try {
        await _recorder.stop();
      } catch (_) {}
    }
    _stopTimer();
    final oldPath = _audioPath;
    if (oldPath != null && File(oldPath).existsSync()) {
      try {
        await File(oldPath).delete();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _audioPath = null;
      _elapsedSeconds = 0;
      _state = _RecordState.idle;
    });
  }

  Future<void> _importAudioFile() async {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: true,
        allowMultiple: false,
      );
      if (result == null || result.files.isEmpty) return;

      final picked = result.files.single;
      final Uint8List? bytes = picked.bytes ??
          (picked.path != null && File(picked.path!).existsSync()
              ? await File(picked.path!).readAsBytes()
              : null);
      if (bytes == null || bytes.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isAr
                  ? 'تعذر قراءة الملف الصوتي المختار.'
                  : 'Could not read the selected audio file.',
            ),
          ),
        );
        return;
      }

      if (bytes.length > 18 * 1024 * 1024) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isAr
                  ? 'حجم الملف الصوتي كبير جداً (الحد الأقصى 18 ميجابايت).'
                  : 'Audio file is too large (max 18 MB).',
            ),
          ),
        );
        return;
      }

      final tempDir = await getTemporaryDirectory();
      final ext = picked.extension?.isNotEmpty == true
          ? picked.extension!.toLowerCase()
          : 'm4a';
      final savedPath =
          '${tempDir.path}/imported_audio_${DateTime.now().millisecondsSinceEpoch}.$ext';
      await File(savedPath).writeAsBytes(bytes, flush: true);

      if (!mounted) return;
      setState(() {
        _audioPath = savedPath;
        _audioMimeType = _guessMimeType(picked.name);
        _state = _RecordState.ready;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr ? 'تعذر استيراد الملف الصوتي: $e' : 'Audio import failed: $e',
          ),
        ),
      );
    }
  }

  Future<void> _transcribeAndOpenReview() async {
    if (_audioPath == null || !File(_audioPath!).existsSync() || _isProcessing) {
      return;
    }

    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final keyStorage = SecureKeyStorage();
    final geminiEngine = GeminiOcrEngine(keyStorage: keyStorage);

    if (!await geminiEngine.isConfigured()) {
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
            isAr ? 'مطلوب تفعيل مفتاح Gemini' : 'Gemini API Key Required',
          ),
          content: Text(
            isAr
                ? 'لتحويل الإملاء الصوتي بدقة وتنسيق احترافي عبر Gemini، يرجى إضافة مفتاح Gemini API في الإعدادات أولاً.'
                : 'Please add your Gemini API key in Settings to transcribe and format voice dictation.',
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

    setState(() {
      _isProcessing = true;
      _progressLabel = isAr
          ? 'جاري تحويل الإملاء الصوتي وتنسيقه عبر Gemini…'
          : 'Transcribing and formatting audio with Gemini…';
    });

    try {
      final audioBytes = await File(_audioPath!).readAsBytes();
      final db = ref.read(appDatabaseProvider);
      final dictTerms = await db.topDictionaryTerms(limit: 60);
      final preserveBreaks = ref.read(preserveLineBreaksProvider);
      final allowHeadingRewrite = ref.read(allowHeadingRewriteProvider);

      final layouts = await geminiEngine.runAudioDictation(
        audioBytes: audioBytes,
        mimeType: _audioMimeType,
        context: OcrRequestContext(
          documentType: DocumentTypeHint.mixed,
          expectedLanguages: _expectedLanguages,
          personalDictionaryTerms: dictTerms,
          preserveLineBreaks: preserveBreaks,
          handwritingMode: false,
          allowHeadingRewrite: allowHeadingRewrite,
        ),
      );

      final docId = const Uuid().v4();
      final now = DateTime.now();
      final customTitle = _titleCtrl.text.trim();
      final title = customTitle.isNotEmpty
          ? customTitle
          : (isAr
              ? 'إملاء صوتي ${now.day}/${now.month} - ${now.hour}:${now.minute.toString().padLeft(2, '0')}'
              : 'Voice note ${now.day}/${now.month} - ${now.hour}:${now.minute.toString().padLeft(2, '0')}');

      await db.saveDocument(
        DocumentRecord(
          id: docId,
          title: title,
          createdAt: now,
          updatedAt: now,
          pageCount: layouts.length,
          documentType: DocumentTypeHint.mixed,
          expectedLanguages: _expectedLanguages,
        ),
      );

      for (var i = 0; i < layouts.length; i++) {
        final layout = layouts[i];
        await db.savePage(
          DocumentPageRecord(
            id: const Uuid().v4(),
            documentId: docId,
            pageIndex: i,
            originalImagePath: '',
            enhancedImagePath: null,
            layout: layout,
            overallConfidence: layout.overallConfidence == 0
                ? 0.96
                : layout.overallConfidence,
          ),
        );
      }

      await ref
          .read(appPreferencesProvider.notifier)
          .incrementDailyUsage(layouts.length);
      ref.invalidate(documentsListProvider);

      if (!mounted) return;
      setState(() => _isProcessing = false);
      context.pushReplacement('/review/$docId');
    } catch (e) {
      if (!mounted) return;
      setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr
                ? 'تعذر تحويل الإملاء الصوتي: $e'
                : 'Voice transcription failed: $e',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final theme = Theme.of(context);

    final statusText = switch (_state) {
      _RecordState.idle => isAr
          ? 'اضغط على زر الميكروفون لبدء الإملاء الصوتي'
          : 'Tap the microphone button to start dictating',
      _RecordState.recording =>
        isAr ? 'جاري التسجيل… تحدّث بوضوح' : 'Recording… speak clearly',
      _RecordState.paused =>
        isAr ? 'التسجيل متوقف مؤقتاً' : 'Recording paused',
      _RecordState.ready => isAr
          ? 'التسجيل جاهز! اضغط «تحويل ومراجعة» لإنشاء المستند'
          : 'Recording ready! Tap "Transcribe & Review"',
    };

    final micColor = _state == _RecordState.recording
        ? Colors.redAccent
        : (_state == _RecordState.paused
            ? Colors.orange
            : theme.colorScheme.primary);

    return GlassScaffoldBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(isAr ? 'إملاء صوتي جديد' : 'New Voice Dictation'),
        ),
        body: Stack(
          children: [
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Language selector
                    SegmentedButton<String>(
                      segments: [
                        ButtonSegment(
                          value: 'ar+en',
                          label: Text(isAr ? 'عربي + English' : 'Arabic + Eng'),
                        ),
                        ButtonSegment(
                          value: 'ar',
                          label: Text(isAr ? 'عربي فقط' : 'Arabic'),
                        ),
                        const ButtonSegment(
                          value: 'en',
                          label: Text('English'),
                        ),
                      ],
                      selected: {_selectedLangMode},
                      onSelectionChanged: (s) =>
                          setState(() => _selectedLangMode = s.first),
                    ),
                    const SizedBox(height: 12),
                    // Optional document title
                    GlassContainer(
                      borderRadius: 16,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      child: TextField(
                        controller: _titleCtrl,
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          icon: const Icon(Icons.title_rounded),
                          hintText: isAr
                              ? 'عنوان المستند (اختياري)'
                              : 'Document title (optional)',
                        ),
                      ),
                    ),
                    const Spacer(),
                    // Center recording card
                    GlassContainer(
                      borderRadius: 28,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 30,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 108,
                            height: 108,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: micColor.withOpacity(0.14),
                              border: Border.all(
                                color: micColor.withOpacity(0.55),
                                width: 2.5,
                              ),
                            ),
                            child: Icon(
                              _state == _RecordState.recording
                                  ? Icons.graphic_eq_rounded
                                  : (_state == _RecordState.ready
                                      ? Icons.check_rounded
                                      : Icons.mic_rounded),
                              size: 52,
                              color: micColor,
                            ),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            _formattedDuration,
                            style: theme.textTheme.displaySmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            statusText,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (_state == _RecordState.ready &&
                              _audioPath != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              _audioPath!.split(RegExp(r'[\\/]')).last,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const Spacer(),
                    // Action buttons
                    if (_state == _RecordState.idle) ...[
                      FilledButton.icon(
                        onPressed: _isProcessing ? null : _startRecording,
                        icon: const Icon(Icons.mic_rounded),
                        label: Text(
                          isAr ? 'بدء التسجيل الصوتي' : 'Start recording',
                        ),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _isProcessing ? null : _importAudioFile,
                        icon: const Icon(Icons.audio_file_outlined),
                        label: Text(
                          isAr
                              ? 'أو استيراد ملف صوتي من الجهاز'
                              : 'Or import an audio file',
                        ),
                      ),
                    ] else if (_state == _RecordState.recording ||
                        _state == _RecordState.paused) ...[
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _state == _RecordState.recording
                                  ? _pauseRecording
                                  : _resumeRecording,
                              icon: Icon(
                                _state == _RecordState.recording
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                              ),
                              label: Text(
                                _state == _RecordState.recording
                                    ? (isAr ? 'إيقاف مؤقت' : 'Pause')
                                    : (isAr ? 'استئناف' : 'Resume'),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _stopRecording,
                              icon: const Icon(Icons.stop_rounded),
                              label: Text(isAr ? 'إنهاء التسجيل' : 'Finish'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: _discardRecording,
                        icon: const Icon(Icons.delete_outline),
                        label: Text(isAr ? 'إلغاء التسجيل' : 'Discard'),
                      ),
                    ] else if (_state == _RecordState.ready) ...[
                      FilledButton.icon(
                        onPressed:
                            _isProcessing ? null : _transcribeAndOpenReview,
                        icon: const Icon(Icons.auto_awesome),
                        label: Text(
                          isAr
                              ? 'تحويل إلى مستند للمراجعة'
                              : 'Transcribe & Review',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _isProcessing
                                  ? null
                                  : () async {
                                      await _discardRecording();
                                      await _startRecording();
                                    },
                              icon: const Icon(Icons.refresh_rounded),
                              label: Text(isAr ? 'إعادة التسجيل' : 'Re-record'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _isProcessing ? null : _importAudioFile,
                              icon: const Icon(Icons.audio_file_outlined),
                              label: Text(isAr ? 'ملف آخر' : 'Another file'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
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

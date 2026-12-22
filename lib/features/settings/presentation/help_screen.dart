import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/glass_widgets.dart';
import 'settings_screen.dart';

enum _HelpMode { simple, detailed }

/// User Guide / Help screen with two modes:
/// 1) Simple Quick Guide (overview in 5 clear steps)
/// 2) Full Detailed Guide (expandable sections covering every feature)
class HelpScreen extends ConsumerStatefulWidget {
  const HelpScreen({super.key});

  @override
  ConsumerState<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends ConsumerState<HelpScreen> {
  _HelpMode _mode = _HelpMode.simple;

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(appPreferencesProvider);
    final isAr = prefs.languageCode == 'ar';
    final theme = Theme.of(context);

    return GlassScaffoldBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(
            isAr ? 'دليل الاستخدام والمساعدة' : 'Help & User Guide',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 28),
          children: [
            // Mode Switcher: Simple vs Detailed
            GlassContainer(
              borderRadius: 20,
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    isAr
                        ? 'اختر طريقة عرض الدليل:'
                        : 'Choose guide detail level:',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<_HelpMode>(
                    segments: [
                      ButtonSegment(
                        value: _HelpMode.simple,
                        icon: const Icon(Icons.flash_on_outlined, size: 18),
                        label: Text(isAr ? 'شرح مبسّط' : 'Quick Guide'),
                      ),
                      ButtonSegment(
                        value: _HelpMode.detailed,
                        icon: const Icon(Icons.menu_book_outlined, size: 18),
                        label: Text(isAr ? 'شرح تفصيلي' : 'Detailed Guide'),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (s) => setState(() => _mode = s.first),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            if (_mode == _HelpMode.simple) ...[
              ..._buildSimpleSteps(context, isAr),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: () => setState(() => _mode = _HelpMode.detailed),
                icon: const Icon(Icons.menu_book_rounded),
                label: Text(
                  isAr
                      ? 'عرض الشرح التفصيلي الشامل لكل المزايا'
                      : 'View Full Detailed Guide',
                ),
              ),
            ] else ...[
              ..._buildDetailedSections(context, isAr),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildSimpleSteps(BuildContext context, bool isAr) {
    final steps = isAr
        ? const [
            (
              Icons.document_scanner_outlined,
              '1. التصوير أو الاستيراد',
              'اضغط «مسح مستند جديد» لتصوير الورق بالكاميرا أو استيراد صور من المعرض أو ملف PDF كامل (حتى لو متعدد الصفحات).',
            ),
            (
              Icons.auto_awesome_outlined,
              '2. التحويل الذكي إلى نص رقمي',
              'اختر نوع المستند واللغة ثم اضغط «بدء استخراج النص». يقوم المحرك بتحويل النص العربي والإنجليزي (مطبوع أو بخط اليد) مع الجداول والعناوين والفقرات.',
            ),
            (
              Icons.edit_document,
              '3. المراجعة والتعديل في Word أو داخل التطبيق',
              'يمكنك معاينة النص المنسّق، أو الضغط على «تعديل في Word» لفتح الملف بملء الشاشة داخل تطبيق Microsoft Word، أو التعديل مباشرة داخل التطبيق.',
            ),
            (
              Icons.save_alt_rounded,
              '4. التصدير والحفظ أو المشاركة',
              'صدّر المستند بصيغة Word (.docx) أو PDF أو صورة PNG أو نص عادي، واحفظه محلياً على هاتفك أو شاركه مباشرة عبر واتساب وغيره.',
            ),
            (
              Icons.tune_rounded,
              '5. تخصيص التنسيق وحفظ وضعك المفضل',
              'من الإعدادات يمكنك اختيار حجم الورق، الهوامش، الخط، ألوان العناوين والإطار، العلامة المائية، اللوجو، ورابط الموقع مع QR Code — ثم حفظها بضغطة زر كوضع مفضل.',
            ),
          ]
        : const [
            (
              Icons.document_scanner_outlined,
              '1. Scan or Import',
              'Tap "Scan new document" to capture pages with the camera, import photos from Gallery, or pick a multi-page PDF.',
            ),
            (
              Icons.auto_awesome_outlined,
              '2. Smart AI Conversion',
              'Optionally choose document type & language, then tap "Start OCR" to convert printed or handwritten Arabic & English pages with tables and headings.',
            ),
            (
              Icons.edit_document,
              '3. Review & Edit in Word',
              'Preview the formatted result, open directly in Microsoft Word for full-screen editing, or edit inside the app.',
            ),
            (
              Icons.save_alt_rounded,
              '4. Export, Save & Share',
              'Export to editable Word (.docx), PDF, Searchable PDF, PNG image, TXT, or Markdown — save locally or share anywhere.',
            ),
            (
              Icons.tune_rounded,
              '5. Customize & Save Favorite Preset',
              'Configure paper size, margins, fonts, heading & border colors, watermark, logo, header date/time, and QR website footer — then save as your Favorite Preset.',
            ),
          ];

    return steps
        .map(
          (s) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: GlassContainer(
              borderRadius: 18,
              padding: const EdgeInsets.all(14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: const Color(0xFF0EA5E9).withOpacity(0.15),
                    ),
                    child: Icon(s.$1, color: const Color(0xFF0EA5E9), size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.$2,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          s.$3,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.5,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        )
        .toList();
  }

  List<Widget> _buildDetailedSections(BuildContext context, bool isAr) {
    final sections = isAr
        ? const [
            (
              Icons.home_outlined,
              'الشاشة الرئيسية وأيقونات التحكم الجانبية',
              '• في أعلى الشاشة يظهر شعار واسم التطبيق.\n'
                  '• على يسار الشاشة شريط أيقونات زجاجي رأسي سريع:\n'
                  '  - أيقونة الترس: فتح الإعدادات.\n'
                  '  - أيقونة EN / ع: التبديل الفوري بين العربية والإنجليزية.\n'
                  '  - أيقونة القمر / الشمس: التبديل بين الوضع النهاري والليلي.\n'
                  '  - أيقونة الاستفهام (؟): فتح شاشة المساعدة هذه.\n'
                  '• شريط البحث الذكي يبحث في مستنداتك المحفوظة مع تجاهل التشكيل واختلاف الهمزات (أ/إ/آ/ا) والتاء المربوطة والهاء.\n'
                  '• يمكنك فرز المستندات (الأحدث / الأقدم / بالاسم)، وإعادة تسمية أو نسخ أو حذف أي مستند.',
            ),
            (
              Icons.camera_alt_outlined,
              'المسح بالكاميرا واستيراد الصور وملفات PDF',
              '• يمكنك تصوير صفحة أو عدة صفحات متتالية، أو استيراد صور من المعرض، أو استيراد ملف PDF كامل مباشرة.\n'
                  '• يمكنك إعادة ترتيب الصفحات أو حذف أي صفحة قبل بدء التحويل.\n'
                  '• نصيحة لأعلى دقة: صوّر في إضاءة جيدة مع إبعاد الظل وتثبيت اليد حتى تظهر النقاط والحروف بوضوح.\n'
                  '• أثناء التحويل يظهر عدّاد وقت مباشر (دقائق:ثوانٍ) مع إمكانية الإلغاء في أي لحظة.',
            ),
            (
              Icons.speed_outlined,
              'الوضع السريع مقابل وضع الدقة القصوى',
              '• الوضع السريع (مرحلة واحدة): مثالي للملفات الكبيرة ويوفر نصف الوقت والحصة.\n'
                  '• عند إيقافه، يُجري المحرك مرحلة تدقيق ثانية لمراجعة النقاط والكلمات الصعبة في خط اليد.\n'
                  '• خيار «الحفاظ على فواصل الأسطر الأصلية» يُبقي كل سطر كما هو في الورقة الأصلية عند تفعيله.',
            ),
            (
              Icons.rate_review_outlined,
              'شاشة المراجعة والتعديل في Microsoft Word',
              '• تعرض شاشة المراجعة معاينة منسّقة للنص (عناوين، فقرات، قوائم، جداول) مع أزرار نسخ الكل والتراجع والإعادة.\n'
                  '• زر «تعديل في Word» يحفظ نسخة Word قابلة للكتابة والتعديل ويفتحها بملء الشاشة في تطبيق Microsoft Word على هاتفك.\n'
                  '• إن لم يكن تطبيق Word مثبتاً لديك، يعرض التطبيق رابط تحميله من Google Play أو يسمح لك بالاستمرار في المحرر الداخلي.\n'
                  '• إذا تعثرت صفحة واحدة بسبب انقطاع لحظي في الإنترنت، يمكنك الضغط على زر إعادة المحاولة لتلك الصفحة فقط دون إعادة تحويل باقي المستند.',
            ),
            (
              Icons.format_paint_outlined,
              'إعدادات تنسيق الصفحة والورق والوضع المفضل',
              '• نظام التخطيط: «التنسيق الذكي» يستغل كامل عرض صفحة A4 بشكل طبيعي ومرتّب، بينما «تنسيق الصفحة الأصلية» يتقيّد بحدود الصفحة الأصلية.\n'
                  '• حجم الورق (A4 الافتراضي / A5 / Letter / Legal) واتجاه الصفحة (طولي / عرضي) ومساحة الهوامش وارتفاع التذييل.\n'
                  '• اختيار الخط العربي لملفات Word (مثل Arial وTimes New Roman وTraditional Arabic وCairo وAmiri).\n'
                  '• تمييز العناوين بلون مخصص وتحتها خط، ترقيم الفقرات أو وضع نقاط، إضافة إطار حول الصفحة بلون تختاره، ونقل الصور والأشكال أو استثنائها.\n'
                  '• حفظ كوضع مفضل ★: احفظ كل إعداداتك الحالية مرة واحدة وطبّقها لاحقاً بضغطة زر.',
            ),
            (
              Icons.branding_watermark_outlined,
              'الرأس والتذييل، اللوجو، العلامة المائية، والـ QR Code',
              '• رأس الصفحة (Header): يمكنك إضافة نص في الصفحة الأولى فقط أو كل الصفحات.\n'
                  '• التاريخ والوقت: يظهر اختيارياً في رأس الصفحة (أعلى اليسار افتراضياً مع إمكانية تغيير موضعه).\n'
                  '• اللوجو أو الصورة المصغّرة: اختر صورة من المعرض وضعها أعلى يمين / منتصف / يسار الصفحة أو كعلامة مائية شفافة في الخلفية.\n'
                  '• العلامة المائية النصية: نص باهت يمتد بالورب عبر الصفحة دون إعاقة القراءة أو الطباعة.\n'
                  '• موقع إلكتروني وQR Code في منتصف تذييل الصفحة: يظهر بحجم مدمج يحافظ على تنسيق الصفحة، ويُحذف الـ QR تلقائياً في الصفحات المزدحمة لحماية التخطيط الأصلي.\n'
                  '• ترقيم الصفحات التلقائي مع اختيار موضعه (يمين / منتصف / يسار).',
            ),
            (
              Icons.file_download_outlined,
              'صيغ التصدير والحفظ المحلي والمشاركة',
              '• Word (.docx): ملف حديث قابل للتعديل الكامل مع دعم RTL والعربية والإنجليزية والجداول والصور.\n'
                  '• PDF منسّق: ملف جاهز للطباعة بخط Amiri العربي.\n'
                  '• PDF قابل للبحث: الصورة الأصلية مع طبقة نص غير مرئية للنسخ والبحث.\n'
                  '• صورة PNG، نص عادي TXT، وMarkdown.\n'
                  '• يمكنك الحفظ مباشرة في أي مجلد على هاتفك أو المشاركة الفورية عبر تطبيقات المحادثة والبريد.',
            ),
            (
              Icons.key_outlined,
              'مفتاح الذكاء الاصطناعي (Gemini) والخصوصية',
              '• الصور تُرسل لحظياً للمعالجة فقط ولا تُحفظ على أي خادم سحابي.\n'
                  '• إذا طُلب منك مفتاح Gemini API، يمكنك لصقه في قسم «مفتاح وإعدادات الذكاء الاصطناعي» بالإعدادات والضغط على «اختبار المفتاح» للتأكد من عمله فوراً.',
            ),
          ]
        : const [
            (
              Icons.home_outlined,
              'Home Screen & Left Vertical Dock',
              '• Top glass card displays the app logo and title.\n'
                  '• Left vertical glass dock provides quick access to: Settings, Language toggle (AR/EN), Light/Dark theme toggle, and this Help guide.\n'
                  '• Arabic-aware Smart Search ignores diacritics and normalizes Alef/Hamza forms.',
            ),
            (
              Icons.camera_alt_outlined,
              'Scanning, Gallery & PDF Import',
              '• Capture single or multi-page documents with your camera, pick images from Gallery, or import full PDF files directly.\n'
                  '• Reorder or delete pages before starting conversion, and track progress with the live MM:SS timer.',
            ),
            (
              Icons.rate_review_outlined,
              'Review & Full-Screen Microsoft Word Editing',
              '• Preview formatted output with Undo/Redo and Copy All.\n'
                  '• Tap "Edit in Word" to open an editable .docx directly in Microsoft Word (with a Play Store shortcut if not installed, or fallback to the in-app editor).',
            ),
            (
              Icons.format_paint_outlined,
              'Page Formatting, Logo, Watermark & QR Footer',
              '• Choose Smart Reflow vs Original Layout, paper size (A4 default), portrait/landscape, margins, Arabic fonts, heading & border colors, and Save/Apply Favorite Preset.\n'
                  '• Add a header text, top-left header date/time, custom logo (top right/center/left or watermark), diagonal text watermark, and a compact center-footer Website + QR Code (auto-omitted on dense pages to protect original layout).',
            ),
            (
              Icons.file_download_outlined,
              'Export Formats & Local Save',
              '• Export to Word (.docx), Typeset PDF, Searchable PDF, PNG, TXT, or Markdown.\n'
                  '• Save directly to device storage or share via Android Share Sheet.',
            ),
          ];

    return sections
        .map(
          (sec) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: GlassContainer(
              borderRadius: 18,
              child: ExpansionTile(
                leading: Icon(sec.$1, color: const Color(0xFF0EA5E9)),
                title: Text(
                  sec.$2,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                  ),
                ),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                children: [
                  Align(
                    alignment:
                        isAr ? Alignment.centerRight : Alignment.centerLeft,
                    child: Text(
                      sec.$3,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.65,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        )
        .toList();
  }
}

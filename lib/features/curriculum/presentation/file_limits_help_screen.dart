import 'package:flutter/material.dart';

import '../../../core/widgets/glass_widgets.dart';

class FileLimitsHelpScreen extends StatelessWidget {
  const FileLimitsHelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final theme = Theme.of(context);

    Widget sectionCard({
      required IconData icon,
      required Color iconColor,
      required String title,
      required List<String> points,
    }) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: GlassContainer(
          borderRadius: 18,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, color: iconColor, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              for (final p in points)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('•  '),
                      Expanded(
                        child: Text(
                          p,
                          style: theme.textTheme.bodyMedium,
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

    return GlassScaffoldBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(
            isAr
                ? 'حدود حجم الملفات والمساعدة'
                : 'File Size Limits & Help',
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              sectionCard(
                icon: Icons.data_usage_rounded,
                iconColor: const Color(0xFF0EA5E9),
                title: isAr
                    ? 'الحدود المسموح بها في مكتبة المناهج'
                    : 'Curriculum Library Size Limits',
                points: isAr
                    ? const [
                        'الصيغة المدعومة: ملفات PDF فقط.',
                        'الحد الأقصى لحجم الملف الواحد: 15 ميجابايت.',
                        'الحد الأقصى لمجموع الملفات المحددة في الطلب الواحد: 18 ميجابايت.',
                        'إذا تجاوزت الملفات المحددة 18 ميجابايت، لن يبدأ التنفيذ وسيظهر تنبيه لتقليل العدد أو الحجم.',
                      ]
                    : const [
                        'Supported format: PDF files only.',
                        'Maximum single file size: 15 MB.',
                        'Maximum combined size per request: 18 MB.',
                        'If selected files exceed 18 MB, processing is paused until you reduce the selection.',
                      ],
              ),
              sectionCard(
                icon: Icons.folder_open_outlined,
                iconColor: const Color(0xFF10B981),
                title: isAr
                    ? 'كيف يحافظ التطبيق على حجمه الصغير؟'
                    : 'How Storage Works',
                points: isAr
                    ? const [
                        'التطبيق لا يدمج الكتب داخل ملف التثبيت، بل يحتفظ فقط بمسار الملف الموجود على جهازك.',
                        'في بعض أجهزة أندرويد التي تخفي المسار المباشر، قد تُحفظ نسخة مؤقتة داخل مجلد التطبيق لضمان قراءتها، وتُحذف تلقائياً عند حذف الملف من المكتبة.',
                        'إذا حذفت الملف الأصلي أو نقلته من جهازك، ستظهر علامة تنبيه بجانبه داخل المكتبة.',
                      ]
                    : const [
                        'Books are not bundled inside the app; only references to your device files are stored.',
                        'On Android devices where direct paths are hidden, a local copy may be stored and is deleted when removed from the library.',
                        'If the original file is moved or deleted, a warning badge appears next to it.',
                      ],
              ),
              sectionCard(
                icon: Icons.content_cut_rounded,
                iconColor: Colors.orange,
                title: isAr
                    ? 'ماذا تفعل إذا كان ملف المنهج أكبر من 15 أو 18 ميجابايت؟'
                    : 'What If a File Is Too Large?',
                points: isAr
                    ? const [
                        'قسّم كتاب المنهج إلى وحدات أو فصول منفصلة بحيث يكون كل ملف أقل من 15 ميجابايت.',
                        'اضغط ملف PDF لتقليل حجم الصور المدمجة داخله قبل إضافته للمكتبة.',
                        'عند إنشاء بنك أسئلة أو ملخص، اختر الوحدة أو الدرس المطلوب فقط بدلاً من تحديد جميع الكتب دفعة واحدة.',
                      ]
                    : const [
                        'Split large textbooks into separate unit/chapter PDFs under 15 MB each.',
                        'Compress PDFs to reduce embedded image sizes before adding them.',
                        'Select only the relevant units when creating a summary or question bank.',
                      ],
              ),
              sectionCard(
                icon: Icons.tips_and_updates_outlined,
                iconColor: const Color(0xFF6366F1),
                title: isAr
                    ? 'نصائح لأفضل ملخص أو بنك أسئلة'
                    : 'Tips for Better Results',
                points: isAr
                    ? const [
                        'حدّد الفصل أو الوحدة بدقة داخل خانة «التعليمات أو النطاق».',
                        'اذكر نوع الأسئلة المطلوبة (مثل: اختيار من متعدد، صح وخطأ، أكمل، مع نموذج الإجابة).',
                        'تُفتح النتيجة مباشرةً في شاشة المراجعة لتعديلها وتصديرها بصيغة Word أو PDF.',
                      ]
                    : const [
                        'Specify the exact chapter or unit in the instructions box.',
                        'Mention the question types you need (MCQ, True/False, answer key).',
                        'The generated document opens directly in the review screen for editing and Word/PDF export.',
                      ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/widgets/glass_widgets.dart';
import '../../export/domain/export_options.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const String developerNameAr = 'يسرى عبدالنعيم';
  static const String developerNameEn = 'Yousry Abdelnaeem (يسرى عبدالنعيم)';
  static const String developerEmail = 'u3mnaiem@gmail.com';

  @override
  Widget build(BuildContext context) {
    final isAr = Localizations.localeOf(context).languageCode == 'ar';
    final theme = Theme.of(context);

    return GlassScaffoldBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(isAr ? 'عن التطبيق' : 'About App'),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            GlassContainer(
              borderRadius: 26,
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.asset(
                      'assets/icon/app_icon.png',
                      width: 88,
                      height: 88,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        width: 88,
                        height: 88,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          gradient: const LinearGradient(
                            colors: [Color(0xFF0EA5E9), Color(0xFF0F4C5C)],
                          ),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'U3',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 28,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'u3 ocr degitizer',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'v1.2.0 • Glass UI Edition',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    isAr
                        ? 'تطبيق احترافي لتحويل المستندات الورقية والمكتوبة بخط اليد وملفات PDF (باللغتين العربية والإنجليزية) إلى نصوص رقمية قابلة للتعديل والتصدير الفوري إلى Word (.docx) و PDF و Searchable PDF وصورة و TXT و Markdown مع الحفاظ على التنسيق والعناوين والجداول والهوامش.'
                        : 'A professional document digitizer that converts handwritten and printed Arabic & English papers and PDFs into editable Word (.docx), PDF, Searchable PDF, Image, TXT, and Markdown files with high layout fidelity.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            GlassContainer(
              borderRadius: 22,
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.person_outline),
                      const SizedBox(width: 10),
                      Text(
                        isAr ? 'اسم المطور' : 'Developer',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        isAr ? developerNameAr : developerNameEn,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 24),
                  Row(
                    children: [
                      const Icon(Icons.email_outlined),
                      const SizedBox(width: 10),
                      Text(
                        isAr ? 'البريد الإلكتروني' : 'Email',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      const SelectableText(
                        developerEmail,
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      await Clipboard.setData(
                        const ClipboardData(text: developerEmail),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            isAr
                                ? 'تم نسخ البريد الإلكتروني: $developerEmail'
                                : 'Copied email: $developerEmail',
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.copy_outlined),
                    label: Text(
                      isAr ? 'نسخ البريد الإلكتروني' : 'Copy Developer Email',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            GlassContainer(
              borderRadius: 18,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(
                '${isAr ? 'التذييل الإجباري للمستندات:' : 'Document footer signature:'} ${ExportFormattingOptions.mandatoryFooterText}',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

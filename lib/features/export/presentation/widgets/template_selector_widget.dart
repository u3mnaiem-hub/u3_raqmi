import 'package:flutter/material.dart';

import '../../domain/export_options.dart';

/// Visual miniature thumbnail cards for selecting [DocumentTemplate]s,
/// optionally paired with live Font Size & Line Spacing sliders.
class TemplateSelectorSection extends StatelessWidget {
  const TemplateSelectorSection({
    super.key,
    required this.formatting,
    required this.isAr,
    required this.onChanged,
    this.showSliders = true,
  });

  final ExportFormattingOptions formatting;
  final bool isAr;
  final ValueChanged<ExportFormattingOptions> onChanged;
  final bool showSliders;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          isAr ? 'قوالب شكل الصفحة (اختر تصميماً)' : 'Page Templates',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 152,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: DocumentTemplate.values.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final tpl = DocumentTemplate.values[index];
              final selected = formatting.template == tpl;
              return _TemplateThumbnailCard(
                template: tpl,
                selected: selected,
                isAr: isAr,
                onTap: () => onChanged(formatting.applyTemplate(tpl)),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Text(
          formatting.template.shortDescription(isAr: isAr),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (showSliders) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(Icons.format_size_rounded, size: 18),
              const SizedBox(width: 6),
              Text(
                isAr
                    ? 'حجم الخط: ${formatting.bodyFontSizePt.toStringAsFixed(1)} pt'
                    : 'Font Size: ${formatting.bodyFontSizePt.toStringAsFixed(1)} pt',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          Slider(
            value: formatting.bodyFontSizePt.clamp(8.5, 18.0),
            min: 8.5,
            max: 18.0,
            divisions: 19,
            label: '${formatting.bodyFontSizePt.toStringAsFixed(1)} pt',
            onChanged: (v) =>
                onChanged(formatting.copyWith(bodyFontSizePt: v)),
          ),
          Row(
            children: [
              const Icon(Icons.format_line_spacing_rounded, size: 18),
              const SizedBox(width: 6),
              Text(
                isAr
                    ? 'تباعد الأسطر (Line Spacing): ${formatting.lineSpacing.toStringAsFixed(2)}'
                    : 'Line Spacing: ${formatting.lineSpacing.toStringAsFixed(2)}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          Slider(
            value: formatting.lineSpacing.clamp(1.0, 2.2),
            min: 1.0,
            max: 2.2,
            divisions: 12,
            label: formatting.lineSpacing.toStringAsFixed(2),
            onChanged: (v) => onChanged(formatting.copyWith(lineSpacing: v)),
          ),
        ],
      ],
    );
  }
}

class _TemplateThumbnailCard extends StatelessWidget {
  const _TemplateThumbnailCard({
    required this.template,
    required this.selected,
    required this.isAr,
    required this.onTap,
  });

  final DocumentTemplate template;
  final bool selected;
  final bool isAr;
  final VoidCallback onTap;

  Color _hexColor(String hex, Color fallback) {
    final v = int.tryParse('0xFF$hex');
    return v == null ? fallback : Color(v);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = _hexColor(
      template.defaultHeadingColorHex,
      const Color(0xFF0F4C5C),
    );
    final calloutBg = _hexColor(
      template.calloutBgHex,
      const Color(0xFFEFF6FF),
    );
    final calloutBar = _hexColor(
      template.calloutBarHex,
      const Color(0xFF0EA5E9),
    );
    final tableBg = _hexColor(
      template.tableHeaderBgHex,
      const Color(0xFFE6F2F5),
    );
    final lineGap = switch (template) {
      DocumentTemplate.academicNotes => 5.5,
      DocumentTemplate.compactPrint => 2.5,
      _ => 4.0,
    };
    final innerPad = template == DocumentTemplate.compactPrint ? 5.0 : 8.0;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 108,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.primaryContainer.withValues(alpha: 0.45)
              : theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? theme.colorScheme.primary
                : theme.colorScheme.outlineVariant,
            width: selected ? 2.2 : 1.0,
          ),
        ),
        child: Column(
          children: [
            // Miniature page sheet preview
            Expanded(
              child: Container(
                width: double.infinity,
                padding: EdgeInsets.all(innerPad),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: template == DocumentTemplate.classicFormal
                        ? const Color(0xFF1F2937)
                        : const Color(0xFFCBD5E1),
                    width: template == DocumentTemplate.classicFormal ? 1.2 : 0.8,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x14000000),
                      blurRadius: 3,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Title / Banner
                    if (template.useTitleBanner)
                      Container(
                        height: 14,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Container(
                          width: 38,
                          height: 3.5,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      )
                    else
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Container(
                            width: 48,
                            height: 4.5,
                            decoration: BoxDecoration(
                              color: accent,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          if (template == DocumentTemplate.smartReport ||
                              template == DocumentTemplate.academicNotes)
                            Container(
                              margin: const EdgeInsets.only(top: 2),
                              height: 1.2,
                              color: accent,
                            ),
                        ],
                      ),
                    SizedBox(height: lineGap + 2),
                    // Body lines
                    _miniLine(1.0),
                    SizedBox(height: lineGap),
                    _miniLine(0.88),
                    SizedBox(height: lineGap),
                    _miniLine(0.95),
                    if (template.showCalloutBox) ...[
                      SizedBox(height: lineGap + 2),
                      Container(
                        height: 13,
                        decoration: BoxDecoration(
                          color: calloutBg,
                          border: Border(
                            right: BorderSide(color: calloutBar, width: 2.5),
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 3,
                        ),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: _miniLine(0.75, color: accent.withValues(alpha: 0.7)),
                        ),
                      ),
                    ] else ...[
                      SizedBox(height: lineGap),
                      _miniLine(0.72),
                      SizedBox(height: lineGap),
                      _miniLine(0.9),
                    ],
                    if (template == DocumentTemplate.smartReport ||
                        template == DocumentTemplate.compactPrint) ...[
                      SizedBox(height: lineGap + 2),
                      Container(
                        height: 6,
                        decoration: BoxDecoration(
                          color: tableBg,
                          border: Border.all(
                            color: const Color(0xFFCBD5E1),
                            width: 0.5,
                          ),
                        ),
                      ),
                      Container(
                        height: 7,
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: const Color(0xFFCBD5E1),
                            width: 0.5,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    // Subtle footer mark
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          width: 22,
                          height: 2,
                          color: const Color(0xFF94A3B8),
                        ),
                        if (template == DocumentTemplate.classicFormal)
                          Container(
                            width: 6,
                            height: 2,
                            color: const Color(0xFF475569),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (selected) ...[
                  Icon(
                    Icons.check_circle_rounded,
                    size: 13,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 3),
                ],
                Flexible(
                  child: Text(
                    template.label(isAr: isAr),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10.2,
                      height: 1.15,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniLine(double widthFactor, {Color color = const Color(0xFF94A3B8)}) {
    return Align(
      alignment: Alignment.centerRight,
      child: FractionallySizedBox(
        widthFactor: widthFactor,
        child: Container(
          height: 2.6,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(1.5),
          ),
        ),
      ),
    );
  }
}

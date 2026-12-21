import 'package:flutter_test/flutter_test.dart';
import 'package:u3_raqmi/core/utils/rich_markdown_parser.dart';
import 'package:u3_raqmi/features/documents/domain/models/layout_models.dart';

void main() {
  group('RichMarkdownParser', () {
    test('parses H1/H2/H3, inline bold/strike, callouts, lists, tables, and page breaks', () {
      const md = '''
# عقد اتفاق رسمي
## أولاً: بيانات الأطراف
تم الاتفاق بين **الطرف الأول** و **الطرف الثاني** على البنود التالية:
- البند الأول مع ~~كلمة مشطوبة~~ واضحة
1. تسليم الملفات في الموعد المحدد

> ملاحظة مهمة: يُحفظ أصل العقد لدى الطرفين.

| البند | القيمة |
| --- | --- |
| الإيجار | 5000 جنيه |

[[PAGE_BREAK]]

## ثانياً: التوقيعات
يُعمل بهذا العقد من تاريخه.
''';

      final pages = RichMarkdownParser.parseMultiPage(md);
      expect(pages.length, 2);

      final p1 = pages[0];
      expect(p1.blocks[0].type, BlockType.heading);
      expect(p1.blocks[0].fontSizeClass, FontSizeClass.title);
      expect(p1.blocks[1].type, BlockType.heading);
      expect(p1.blocks[1].fontSizeClass, FontSizeClass.large);
      expect(p1.blocks.any((b) => b.type == BlockType.listItem), isTrue);
      expect(p1.blocks.any((b) => b.type == BlockType.annotation), isTrue);
      expect(p1.blocks.any((b) => b.type == BlockType.table), isTrue);

      final spans = RichMarkdownParser.parseInlineSpans(
        'بين **الطرف الأول** و ~~نص مشطوب~~ هنا',
      );
      expect(spans.any((s) => s.isBold && s.text == 'الطرف الأول'), isTrue);
      expect(spans.any((s) => s.isStrike && s.text == 'نص مشطوب'), isTrue);
    });
  });
}

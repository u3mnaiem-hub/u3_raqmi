import 'package:flutter_test/flutter_test.dart';
import 'package:u3_raqmi/core/utils/box_converter.dart';
import 'package:u3_raqmi/features/documents/domain/models/layout_models.dart';
import 'package:u3_raqmi/features/ocr/domain/ocr_validator.dart';

void main() {
  group('OcrValidator', () {
    final validator = OcrValidator();

    test('rejects empty block list', () {
      const page = PageLayout(
        widthPx: 2480,
        heightPx: 3508,
        readingDirection: 'rtl',
        blocks: [],
      );
      expect(validator.validate(page).isValid, isFalse);
    });

    test('flags severe line count divergence against Cloud Vision', () {
      const page = PageLayout(
        widthPx: 2480,
        heightPx: 3508,
        readingDirection: 'rtl',
        blocks: [
          OcrBlock(
            id: 'b1',
            type: BlockType.paragraph,
            box: NormalizedBox(left: 0.1, top: 0.1, right: 0.9, bottom: 0.2),
            direction: 'rtl',
            lines: [
              OcrLine(
                text: 'سطر واحد',
                box: NormalizedBox(left: 0.1, top: 0.1, right: 0.9, bottom: 0.2),
                direction: 'rtl',
              ),
            ],
          ),
        ],
      );
      final res = validator.validate(page, cloudVisionLineCount: 15);
      expect(res.isValid, isFalse);
      expect(res.issues.join(' '), contains('Cloud Vision'));
    });
  });
}

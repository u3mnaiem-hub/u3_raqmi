import '../../../../core/utils/box_converter.dart';

enum BlockType {
  heading,
  paragraph,
  listItem,
  table,
  signature,
  stamp,
  figure,
  drawing,
  header,
  footer,
  pageNumber,
  marginNote,
  annotation,
}

enum TextAlignment { right, left, center, justify }

enum FontSizeClass { small, normal, large, title }

enum InkColorClass { black, blue, red, other }

enum LineSpacingClass { tight, normal, loose }

enum ListMarkerType {
  bullet,
  dash,
  number,
  arabicLetter,
  arabicIndicNumber,
}

enum WordFlag {
  uncertain,
  struckThrough,
  underlined,
  bold,
  highlighted,
  circled,
  diacritized,
}

enum DocumentTypeHint {
  letter,
  notes,
  form,
  table,
  exam,
  receipt,
  mixed,
}

class OcrWord {
  const OcrWord({
    required this.text,
    required this.box,
    required this.confidence,
    this.alternatives = const [],
    this.flags = const [],
    this.regionQualityScore = 1.0,
    this.pass2Disagreed = false,
    this.visionDisagreed = false,
    this.selfReportedConfidence = 0.85,
  });

  final String text;
  final NormalizedBox box;
  final double confidence;
  final List<String> alternatives;
  final List<WordFlag> flags;

  // Diagnostic signals used by ConfidenceScorer
  final double regionQualityScore;
  final bool pass2Disagreed;
  final bool visionDisagreed;
  final double selfReportedConfidence;

  bool get isUncertain =>
      flags.contains(WordFlag.uncertain) ||
      text == '[?]' ||
      confidence < 0.78;

  bool get isStruckThrough => flags.contains(WordFlag.struckThrough);
  bool get isBold => flags.contains(WordFlag.bold);
  bool get isUnderlined => flags.contains(WordFlag.underlined);

  OcrWord copyWith({
    String? text,
    NormalizedBox? box,
    double? confidence,
    List<String>? alternatives,
    List<WordFlag>? flags,
    double? regionQualityScore,
    bool? pass2Disagreed,
    bool? visionDisagreed,
    double? selfReportedConfidence,
  }) {
    return OcrWord(
      text: text ?? this.text,
      box: box ?? this.box,
      confidence: confidence ?? this.confidence,
      alternatives: alternatives ?? this.alternatives,
      flags: flags ?? this.flags,
      regionQualityScore: regionQualityScore ?? this.regionQualityScore,
      pass2Disagreed: pass2Disagreed ?? this.pass2Disagreed,
      visionDisagreed: visionDisagreed ?? this.visionDisagreed,
      selfReportedConfidence:
          selfReportedConfidence ?? this.selfReportedConfidence,
    );
  }

  Map<String, dynamic> toJson() => {
        'text': text,
        'box': box.toJson(),
        'confidence': confidence,
        'alternatives': alternatives,
        'flags': flags.map((e) => e.name).toList(),
        'regionQualityScore': regionQualityScore,
        'pass2Disagreed': pass2Disagreed,
        'visionDisagreed': visionDisagreed,
        'selfReportedConfidence': selfReportedConfidence,
      };

  factory OcrWord.fromJson(Map<String, dynamic> json) => OcrWord(
        text: (json['text'] as String?) ?? '',
        box: NormalizedBox.fromJson(
          (json['box'] as Map<String, dynamic>?) ??
              {'box_2d': json['box_2d'] ?? [0, 0, 100, 100]},
        ),
        confidence: (json['confidence'] as num?)?.toDouble() ?? 0.7,
        alternatives: (json['alternatives'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
        flags: ((json['flags'] as List?) ?? const [])
            .map((e) => _parseWordFlag(e.toString()))
            .whereType<WordFlag>()
            .toList(),
        regionQualityScore:
            (json['regionQualityScore'] as num?)?.toDouble() ?? 1.0,
        pass2Disagreed: json['pass2Disagreed'] == true,
        visionDisagreed: json['visionDisagreed'] == true,
        selfReportedConfidence:
            (json['selfReportedConfidence'] as num?)?.toDouble() ??
                (json['confidence'] as num?)?.toDouble() ??
                0.8,
      );
}

class OcrLine {
  const OcrLine({
    required this.text,
    required this.box,
    required this.direction,
    this.baselineAngleDeg = 0.0,
    this.words = const [],
  });

  final String text;
  final NormalizedBox box;
  final String direction; // 'rtl' | 'ltr'
  final double baselineAngleDeg;
  final List<OcrWord> words;

  OcrLine copyWith({
    String? text,
    NormalizedBox? box,
    String? direction,
    double? baselineAngleDeg,
    List<OcrWord>? words,
  }) {
    return OcrLine(
      text: text ?? this.text,
      box: box ?? this.box,
      direction: direction ?? this.direction,
      baselineAngleDeg: baselineAngleDeg ?? this.baselineAngleDeg,
      words: words ?? this.words,
    );
  }

  Map<String, dynamic> toJson() => {
        'text': text,
        'box': box.toJson(),
        'direction': direction,
        'baselineAngleDeg': baselineAngleDeg,
        'words': words.map((w) => w.toJson()).toList(),
      };

  factory OcrLine.fromJson(Map<String, dynamic> json) => OcrLine(
        text: (json['text'] as String?) ?? '',
        box: NormalizedBox.fromJson(
          (json['box'] as Map<String, dynamic>?) ??
              {'box_2d': json['box_2d'] ?? [0, 0, 100, 1000]},
        ),
        direction: (json['direction'] as String?) ?? 'rtl',
        baselineAngleDeg: (json['baselineAngleDeg'] as num?)?.toDouble() ?? 0.0,
        words: ((json['words'] as List?) ?? const [])
            .map((e) => OcrWord.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class ListInfo {
  const ListInfo({
    required this.markerType,
    required this.markerText,
    this.nestingLevel = 0,
  });

  final ListMarkerType markerType;
  final String markerText;
  final int nestingLevel;

  Map<String, dynamic> toJson() => {
        'markerType': markerType.name,
        'markerText': markerText,
        'nestingLevel': nestingLevel,
      };

  factory ListInfo.fromJson(Map<String, dynamic> json) => ListInfo(
        markerType: ListMarkerType.values.firstWhere(
          (e) => e.name == json['markerType'],
          orElse: () => ListMarkerType.bullet,
        ),
        markerText: (json['markerText'] as String?) ?? '•',
        nestingLevel: (json['nestingLevel'] as int?) ?? 0,
      );
}

class TableCellData {
  const TableCellData({
    required this.row,
    required this.col,
    required this.text,
    this.rowSpan = 1,
    this.colSpan = 1,
    this.direction = 'rtl',
  });

  final int row;
  final int col;
  final String text;
  final int rowSpan;
  final int colSpan;
  final String direction;

  Map<String, dynamic> toJson() => {
        'row': row,
        'col': col,
        'text': text,
        'rowSpan': rowSpan,
        'colSpan': colSpan,
        'direction': direction,
      };

  factory TableCellData.fromJson(Map<String, dynamic> json) => TableCellData(
        row: (json['row'] as int?) ?? 0,
        col: (json['col'] as int?) ?? 0,
        text: (json['text'] as String?) ?? '',
        rowSpan: (json['rowSpan'] as int?) ?? 1,
        colSpan: (json['colSpan'] as int?) ?? 1,
        direction: (json['direction'] as String?) ?? 'rtl',
      );
}

class TableData {
  const TableData({
    required this.rows,
    required this.columns,
    required this.cells,
    this.hasBorders = true,
    this.columnDirection = 'rtl',
  });

  final int rows;
  final int columns;
  final List<TableCellData> cells;
  final bool hasBorders;
  final String columnDirection; // 'rtl' starts from the right

  Map<String, dynamic> toJson() => {
        'rows': rows,
        'columns': columns,
        'cells': cells.map((c) => c.toJson()).toList(),
        'hasBorders': hasBorders,
        'columnDirection': columnDirection,
      };

  factory TableData.fromJson(Map<String, dynamic> json) => TableData(
        rows: (json['rows'] as int?) ?? 0,
        columns: (json['columns'] as int?) ?? 0,
        cells: ((json['cells'] as List?) ?? const [])
            .map((e) => TableCellData.fromJson(e as Map<String, dynamic>))
            .toList(),
        hasBorders: json['hasBorders'] != false,
        columnDirection: (json['columnDirection'] as String?) ?? 'rtl',
      );
}

class OcrBlock {
  const OcrBlock({
    required this.id,
    required this.type,
    required this.box,
    required this.direction,
    this.alignment = TextAlignment.right,
    this.indentLevel = 0,
    this.lineSpacing = LineSpacingClass.normal,
    this.spaceBeforePt = 0,
    this.spaceAfterPt = 6,
    this.lines = const [],
    this.fontSizeClass = FontSizeClass.normal,
    this.relativeSizeRatio = 1.0,
    this.inkColor = InkColorClass.black,
    this.listInfo,
    this.tableData,
    this.croppedImagePath,
    this.altText,
    this.linkedTargetBlockId,
  });

  final String id;
  final BlockType type;
  final NormalizedBox box;
  final String direction; // 'rtl' | 'ltr'
  final TextAlignment alignment;
  final int indentLevel;
  final LineSpacingClass lineSpacing;
  final double spaceBeforePt;
  final double spaceAfterPt;
  final List<OcrLine> lines;
  final FontSizeClass fontSizeClass;
  final double relativeSizeRatio;
  final InkColorClass inkColor;
  final ListInfo? listInfo;
  final TableData? tableData;
  final String? croppedImagePath;
  final String? altText;
  final String? linkedTargetBlockId;

  bool get isVisualRegion =>
      type == BlockType.figure ||
      type == BlockType.drawing ||
      type == BlockType.signature ||
      type == BlockType.stamp;

  String plainText({bool preserveLineBreaks = true}) =>
      lines.map((l) => l.text).join(preserveLineBreaks ? '\n' : ' ');

  OcrBlock copyWith({
    List<OcrLine>? lines,
    String? direction,
    TextAlignment? alignment,
    TableData? tableData,
    String? croppedImagePath,
  }) {
    return OcrBlock(
      id: id,
      type: type,
      box: box,
      direction: direction ?? this.direction,
      alignment: alignment ?? this.alignment,
      indentLevel: indentLevel,
      lineSpacing: lineSpacing,
      spaceBeforePt: spaceBeforePt,
      spaceAfterPt: spaceAfterPt,
      lines: lines ?? this.lines,
      fontSizeClass: fontSizeClass,
      relativeSizeRatio: relativeSizeRatio,
      inkColor: inkColor,
      listInfo: listInfo,
      tableData: tableData ?? this.tableData,
      croppedImagePath: croppedImagePath ?? this.croppedImagePath,
      altText: altText,
      linkedTargetBlockId: linkedTargetBlockId,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'box': box.toJson(),
        'direction': direction,
        'alignment': alignment.name,
        'indentLevel': indentLevel,
        'lineSpacing': lineSpacing.name,
        'spaceBeforePt': spaceBeforePt,
        'spaceAfterPt': spaceAfterPt,
        'lines': lines.map((l) => l.toJson()).toList(),
        'fontSizeClass': fontSizeClass.name,
        'relativeSizeRatio': relativeSizeRatio,
        'inkColor': inkColor.name,
        'listInfo': listInfo?.toJson(),
        'tableData': tableData?.toJson(),
        'croppedImagePath': croppedImagePath,
        'altText': altText,
        'linkedTargetBlockId': linkedTargetBlockId,
      };

  factory OcrBlock.fromJson(Map<String, dynamic> json) => OcrBlock(
        id: (json['id'] as String?) ?? 'blk_0',
        type: _parseBlockType((json['type'] as String?) ?? 'paragraph'),
        box: NormalizedBox.fromJson(
          (json['box'] as Map<String, dynamic>?) ??
              {'box_2d': json['box_2d'] ?? [0, 0, 100, 1000]},
        ),
        direction: (json['direction'] as String?) ?? 'rtl',
        alignment: TextAlignment.values.firstWhere(
          (e) => e.name == json['alignment'],
          orElse: () => TextAlignment.right,
        ),
        indentLevel: (json['indentLevel'] as int?) ?? 0,
        lineSpacing: LineSpacingClass.values.firstWhere(
          (e) => e.name == json['lineSpacing'],
          orElse: () => LineSpacingClass.normal,
        ),
        spaceBeforePt: (json['spaceBeforePt'] as num?)?.toDouble() ?? 0,
        spaceAfterPt: (json['spaceAfterPt'] as num?)?.toDouble() ?? 6,
        lines: ((json['lines'] as List?) ?? const [])
            .map((e) => OcrLine.fromJson(e as Map<String, dynamic>))
            .toList(),
        fontSizeClass: FontSizeClass.values.firstWhere(
          (e) => e.name == json['fontSizeClass'],
          orElse: () => FontSizeClass.normal,
        ),
        relativeSizeRatio:
            (json['relativeSizeRatio'] as num?)?.toDouble() ?? 1.0,
        inkColor: InkColorClass.values.firstWhere(
          (e) => e.name == json['inkColor'],
          orElse: () => InkColorClass.black,
        ),
        listInfo: json['listInfo'] is Map<String, dynamic>
            ? ListInfo.fromJson(json['listInfo'] as Map<String, dynamic>)
            : null,
        tableData: json['tableData'] is Map<String, dynamic>
            ? TableData.fromJson(json['tableData'] as Map<String, dynamic>)
            : null,
        croppedImagePath: json['croppedImagePath'] as String?,
        altText: json['altText'] as String?,
        linkedTargetBlockId: json['linkedTargetBlockId'] as String?,
      );
}

class PageMargins {
  const PageMargins({
    this.top = 0.06,
    this.bottom = 0.06,
    this.left = 0.06,
    this.right = 0.06,
  });

  final double top;
  final double bottom;
  final double left;
  final double right;

  Map<String, dynamic> toJson() => {
        'top': top,
        'bottom': bottom,
        'left': left,
        'right': right,
      };

  factory PageMargins.fromJson(Map<String, dynamic> json) => PageMargins(
        top: (json['top'] as num?)?.toDouble() ?? 0.06,
        bottom: (json['bottom'] as num?)?.toDouble() ?? 0.06,
        left: (json['left'] as num?)?.toDouble() ?? 0.06,
        right: (json['right'] as num?)?.toDouble() ?? 0.06,
      );
}

class PageLayout {
  const PageLayout({
    required this.widthPx,
    required this.heightPx,
    required this.readingDirection,
    this.physicalWidthMm = 210,
    this.physicalHeightMm = 297,
    this.orientationDegrees = 0,
    this.margins = const PageMargins(),
    this.columnsCount = 1,
    this.hasRuledLines = false,
    this.hasGrid = false,
    this.blocks = const [],
    this.overallConfidence = 0.0,
    this.engineUsed = 'gemini',
  });

  final int widthPx;
  final int heightPx;
  final double physicalWidthMm;
  final double physicalHeightMm;
  final int orientationDegrees; // 0 | 90 | 180 | 270
  final String readingDirection; // 'rtl' | 'ltr'
  final PageMargins margins;
  final int columnsCount;
  final bool hasRuledLines;
  final bool hasGrid;
  final List<OcrBlock> blocks;
  final double overallConfidence;
  final String engineUsed;

  List<OcrWord> get allWords => [
        for (final b in blocks)
          for (final l in b.lines) ...l.words,
      ];

  List<OcrWord> get uncertainWords =>
      allWords.where((w) => w.isUncertain).toList();

  Map<String, dynamic> toJson() => {
        'widthPx': widthPx,
        'heightPx': heightPx,
        'physicalWidthMm': physicalWidthMm,
        'physicalHeightMm': physicalHeightMm,
        'orientationDegrees': orientationDegrees,
        'readingDirection': readingDirection,
        'margins': margins.toJson(),
        'columnsCount': columnsCount,
        'hasRuledLines': hasRuledLines,
        'hasGrid': hasGrid,
        'blocks': blocks.map((b) => b.toJson()).toList(),
        'overallConfidence': overallConfidence,
        'engineUsed': engineUsed,
      };

  factory PageLayout.fromJson(Map<String, dynamic> json) => PageLayout(
        widthPx: (json['widthPx'] as int?) ?? 2480,
        heightPx: (json['heightPx'] as int?) ?? 3508,
        physicalWidthMm: (json['physicalWidthMm'] as num?)?.toDouble() ?? 210,
        physicalHeightMm: (json['physicalHeightMm'] as num?)?.toDouble() ?? 297,
        orientationDegrees: (json['orientationDegrees'] as int?) ?? 0,
        readingDirection: (json['readingDirection'] as String?) ?? 'rtl',
        margins: json['margins'] is Map<String, dynamic>
            ? PageMargins.fromJson(json['margins'] as Map<String, dynamic>)
            : const PageMargins(),
        columnsCount: (json['columnsCount'] as int?) ?? 1,
        hasRuledLines: json['hasRuledLines'] == true,
        hasGrid: json['hasGrid'] == true,
        blocks: ((json['blocks'] as List?) ?? const [])
            .map((e) => OcrBlock.fromJson(e as Map<String, dynamic>))
            .toList(),
        overallConfidence:
            (json['overallConfidence'] as num?)?.toDouble() ?? 0.0,
        engineUsed: (json['engineUsed'] as String?) ?? 'gemini',
      );
}

BlockType _parseBlockType(String raw) {
  switch (raw) {
    case 'list_item':
    case 'listItem':
      return BlockType.listItem;
    case 'page_number':
    case 'pageNumber':
      return BlockType.pageNumber;
    case 'margin_note':
    case 'marginNote':
      return BlockType.marginNote;
    default:
      return BlockType.values.firstWhere(
        (e) => e.name == raw,
        orElse: () => BlockType.paragraph,
      );
  }
}

WordFlag? _parseWordFlag(String raw) {
  switch (raw) {
    case 'struck_through':
    case 'struckThrough':
      return WordFlag.struckThrough;
    default:
      for (final f in WordFlag.values) {
        if (f.name == raw) return f;
      }
      return null;
  }
}

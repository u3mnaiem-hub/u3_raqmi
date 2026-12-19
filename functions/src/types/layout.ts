export interface NormalizedBox {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface OcrWord {
  text: string;
  box: NormalizedBox;
  confidence: number;
  alternatives?: string[];
  flags?: string[];
}

export interface OcrLine {
  text: string;
  box: NormalizedBox;
  direction: "rtl" | "ltr";
  baselineAngleDeg?: number;
  words: OcrWord[];
}

export interface TableCellData {
  row: number;
  col: number;
  text: string;
  rowSpan?: number;
  colSpan?: number;
  direction?: "rtl" | "ltr";
}

export interface TableData {
  rows: number;
  columns: number;
  cells: TableCellData[];
  hasBorders?: boolean;
  columnDirection?: "rtl" | "ltr";
}

export interface OcrBlock {
  id: string;
  type:
    | "heading"
    | "paragraph"
    | "listItem"
    | "list_item"
    | "table"
    | "signature"
    | "stamp"
    | "figure"
    | "drawing"
    | "header"
    | "footer"
    | "pageNumber"
    | "page_number"
    | "marginNote"
    | "margin_note"
    | "annotation";
  box: NormalizedBox;
  direction: "rtl" | "ltr";
  alignment?: "right" | "left" | "center" | "justify";
  indentLevel?: number;
  spaceBeforePt?: number;
  spaceAfterPt?: number;
  lines: OcrLine[];
  fontSizeClass?: "small" | "normal" | "large" | "title";
  relativeSizeRatio?: number;
  tableData?: TableData;
}

export interface PageLayout {
  widthPx: number;
  heightPx: number;
  physicalWidthMm?: number;
  physicalHeightMm?: number;
  readingDirection: "rtl" | "ltr";
  margins?: { top: number; bottom: number; left: number; right: number };
  blocks: OcrBlock[];
}

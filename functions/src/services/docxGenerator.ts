import {
  AlignmentType,
  BorderStyle,
  Document,
  Footer,
  FrameAnchorType,
  Header,
  HeadingLevel,
  Packer,
  PageBreak,
  PageNumber,
  PageOrientation,
  Paragraph,
  Table,
  TableCell,
  TableRow,
  TextRun,
  UnderlineType,
  WidthType,
} from "docx";
import { OcrBlock, PageLayout, TableData } from "../types/layout";

const ARABIC_CHAR_RE = /[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]/;
const LATIN_CHAR_RE = /[A-Za-z]/;
const MM_TO_TWIPS = 56.6929; // 1 mm ≈ 56.6929 twips

export const SUPPORTED_ARABIC_FONTS = [
  "Arial",
  "Times New Roman",
  "Traditional Arabic",
  "Sakkal Majalla",
  "Cairo",
  "Amiri",
] as const;

export interface ExportFormattingPayload {
  smartReflowLayout?: boolean;
  paperSize?: "a4" | "a5" | "letter" | "legal";
  orientation?: "portrait" | "landscape";
  marginMm?: number;
  footerHeightMm?: number;
  headerMode?: "none" | "firstPageOnly" | "allPages";
  headerText?: string;
  includeSourceImages?: boolean;
  styleHeadingsColorUnderline?: boolean;
  autoNumberPages?: boolean;
  paragraphListStyle?: "none" | "numbered" | "bullets";
  addPageBorder?: boolean;
  includeDateTimeFooter?: boolean;
}

export interface ExportDocxPayload {
  title: string;
  mode: "flow" | "exactPosition";
  preserveLineBreaks: boolean;
  arabicFontFamily: string;
  arabicLocale: string;
  formatting?: ExportFormattingPayload;
  pages: PageLayout[];
}

interface ScriptRun {
  text: string;
  isRtl: boolean;
}

function splitByScript(text: string, defaultDir: "rtl" | "ltr"): ScriptRun[] {
  if (!text) return [];
  const runs: ScriptRun[] = [];
  let buf = "";
  let currentRtl: boolean | null = null;

  for (const ch of Array.from(text)) {
    const isAr = ARABIC_CHAR_RE.test(ch);
    const isLat = LATIN_CHAR_RE.test(ch);
    const charRtl: boolean = isAr ? true : isLat ? false : (currentRtl ?? defaultDir === "rtl");

    if (currentRtl === null) {
      currentRtl = charRtl;
    } else if (charRtl !== currentRtl) {
      runs.push({ text: buf, isRtl: currentRtl });
      buf = "";
      currentRtl = charRtl;
    }
    buf += ch;
  }
  if (buf) runs.push({ text: buf, isRtl: currentRtl ?? defaultDir === "rtl" });
  return runs;
}

function mapAlignment(
  alignment: OcrBlock["alignment"],
  isRtl: boolean
): (typeof AlignmentType)[keyof typeof AlignmentType] {
  switch (alignment) {
    case "center":
      return AlignmentType.CENTER;
    case "justify":
      return AlignmentType.BOTH;
    case "left":
      return isRtl ? AlignmentType.END : AlignmentType.START;
    case "right":
    default:
      return isRtl ? AlignmentType.START : AlignmentType.END;
  }
}

function fontHalfPoints(block: OcrBlock): number {
  const ratio = block.relativeSizeRatio || 1.0;
  const base =
    block.fontSizeClass === "title"
      ? 36
      : block.fontSizeClass === "large"
      ? 28
      : block.fontSizeClass === "small"
      ? 20
      : 24;
  return Math.round(base * Math.max(0.7, Math.min(2.2, ratio)));
}

function buildTextRuns(
  text: string,
  dir: "rtl" | "ltr",
  fontFamily: string,
  arabicLocale: string,
  sizeHalfPt: number,
  bold: boolean,
  strike: boolean,
  underline = false,
  color?: string
): TextRun[] {
  return splitByScript(text, dir).map(
    (r) =>
      new TextRun({
        text: r.text,
        rightToLeft: r.isRtl,
        font: {
          ascii: fontFamily,
          hAnsi: fontFamily,
          cs: fontFamily,
          eastAsia: fontFamily,
        },
        size: sizeHalfPt,
        sizeComplexScript: sizeHalfPt,
        bold,
        boldComplexScript: bold,
        strike,
        underline: underline ? { type: UnderlineType.SINGLE } : undefined,
        color,
        language: {
          value: "en-US",
          bidirectional: arabicLocale,
        },
      })
  );
}

function buildTable(
  tableData: TableData,
  fontFamily: string,
  arabicLocale: string
): Table {
  const grid: string[][] = Array.from({ length: tableData.rows }, () =>
    Array.from({ length: tableData.columns }, () => "")
  );
  for (const cell of tableData.cells) {
    if (cell.row < tableData.rows && cell.col < tableData.columns) {
      grid[cell.row][cell.col] = cell.text;
    }
  }

  const borderStyle = tableData.hasBorders === false ? BorderStyle.NONE : BorderStyle.SINGLE;
  return new Table({
    width: { size: 100, type: WidthType.PERCENTAGE },
    visuallyRightToLeft: (tableData.columnDirection || "rtl") === "rtl",
    borders: {
      top: { style: borderStyle, size: 4, color: "666666" },
      bottom: { style: borderStyle, size: 4, color: "666666" },
      left: { style: borderStyle, size: 4, color: "666666" },
      right: { style: borderStyle, size: 4, color: "666666" },
      insideHorizontal: { style: borderStyle, size: 4, color: "999999" },
      insideVertical: { style: borderStyle, size: 4, color: "999999" },
    },
    rows: grid.map(
      (row) =>
        new TableRow({
          children: row.map(
            (cellText) =>
              new TableCell({
                children: [
                  new Paragraph({
                    bidirectional: (tableData.columnDirection || "rtl") === "rtl",
                    children: buildTextRuns(
                      cellText,
                      tableData.columnDirection || "rtl",
                      fontFamily,
                      arabicLocale,
                      22,
                      false,
                      false
                    ),
                  }),
                ],
              })
          ),
        })
    ),
  });
}

export async function generateDocxBuffer(
  payload: ExportDocxPayload
): Promise<Buffer> {
  const fontFamily = payload.arabicFontFamily || "Arial";
  const arabicLocale = payload.arabicLocale || "ar-EG";
  const fmt = payload.formatting || {};
  const smartA4 = fmt.smartReflowLayout !== false;
  const isExact = !smartA4 && payload.mode === "exactPosition";
  const paperMap: Record<string, [number, number]> = {
    a4: [210, 297],
    a5: [148, 210],
    letter: [215.9, 279.4],
    legal: [215.9, 355.6],
  };
  const [baseW, baseH] = paperMap[fmt.paperSize || "a4"] || paperMap.a4;
  const isLandscape = fmt.orientation === "landscape";
  const pageWidthTwips = Math.round((isLandscape ? baseH : baseW) * MM_TO_TWIPS);
  const pageHeightTwips = Math.round((isLandscape ? baseW : baseH) * MM_TO_TWIPS);
  const marginTwips = Math.round((fmt.marginMm ?? 16) * MM_TO_TWIPS);
  const footerTwips = Math.round((fmt.footerHeightMm ?? 10) * MM_TO_TWIPS);
  const bottomMarginTwips = Math.max(marginTwips, footerTwips + 360);
  const children: (Paragraph | Table)[] = [];
  let paragraphCounter = 0;
  const hasExistingPageNumbers = payload.pages.some((p) =>
    (p.blocks || []).some(
      (b) => b.type === "pageNumber" || b.type === "page_number"
    )
  );

  payload.pages.forEach((page, pageIndex) => {
    const pw = Math.round((page.physicalWidthMm || 210) * MM_TO_TWIPS);
    const ph = Math.round((page.physicalHeightMm || 297) * MM_TO_TWIPS);

    for (const block of page.blocks || []) {
      const isRtl = block.direction === "rtl";
      const isVisual =
        block.type === "figure" ||
        block.type === "drawing" ||
        block.type === "signature" ||
        block.type === "stamp";
      if (isVisual && fmt.includeSourceImages === false) {
        continue;
      }

      if (block.type === "table" && block.tableData) {
        children.push(buildTable(block.tableData, fontFamily, arabicLocale));
        continue;
      }

      const sizeHalfPt = fontHalfPoints(block);
      const isHeading = block.type === "heading";
      const styleHeading = isHeading && !!fmt.styleHeadingsColorUnderline;
      const lineTexts =
        !smartA4 && payload.preserveLineBreaks
          ? (block.lines || []).map((l) => l.text)
          : [
              (block.lines || [])
                .map((l) => l.text.trim())
                .filter((t) => t.length > 0)
                .join(" ")
                .replace(/\s{2,}/g, " "),
            ];

      if (
        block.type === "paragraph" &&
        lineTexts.length > 0 &&
        lineTexts[0].trim().length > 0
      ) {
        if (fmt.paragraphListStyle === "numbered") {
          paragraphCounter += 1;
          lineTexts[0] = `${paragraphCounter}. ${lineTexts[0]}`;
        } else if (fmt.paragraphListStyle === "bullets") {
          lineTexts[0] = `• ${lineTexts[0]}`;
        }
      }

      if (isExact && block.box) {
        // Exact-position mode: positioned Word frame anchored to page coordinates.
        const xTwips = Math.max(0, Math.round(block.box.left * pw));
        const yTwips = Math.max(0, Math.round(block.box.top * ph));
        const wTwips = Math.max(
          720,
          Math.round((block.box.right - block.box.left) * pw)
        );
        const hTwips = Math.max(
          240,
          Math.round((block.box.bottom - block.box.top) * ph)
        );
        children.push(
          new Paragraph({
            bidirectional: isRtl,
            alignment: mapAlignment(block.alignment, isRtl),
            frame: {
              type: "absolute",
              position: { x: xTwips, y: yTwips },
              width: wTwips,
              height: hTwips,
              anchor: {
                horizontal: FrameAnchorType.PAGE,
                vertical: FrameAnchorType.PAGE,
              },
              space: { horizontal: 0, vertical: 0 },
            },
            children: buildTextRuns(
              lineTexts.join("\n"),
              block.direction,
              fontFamily,
              arabicLocale,
              sizeHalfPt,
              isHeading,
              false,
              styleHeading,
              styleHeading ? "0F4C5C" : undefined
            ),
          })
        );
        continue;
      }

      lineTexts.forEach((lineText, idx) => {
        const hasStrike = (block.lines?.[idx]?.words || []).some((w) =>
          (w.flags || []).includes("struck_through") ||
          (w.flags || []).includes("struckThrough")
        );
        children.push(
          new Paragraph({
            bidirectional: isRtl,
            alignment:
              smartA4 && block.type === "paragraph" && lineText.length > 45
                ? AlignmentType.BOTH
                : mapAlignment(block.alignment, isRtl),
            heading: isHeading ? HeadingLevel.HEADING_2 : undefined,
            spacing: {
              before: (block.spaceBeforePt || 0) * 20,
              after: (block.spaceAfterPt || 6) * 20,
            },
            children: buildTextRuns(
              lineText,
              block.direction,
              fontFamily,
              arabicLocale,
              sizeHalfPt,
              isHeading,
              hasStrike,
              styleHeading,
              styleHeading ? "0F4C5C" : undefined
            ),
          })
        );
      });
    }

    if (!smartA4 && pageIndex < payload.pages.length - 1) {
      children.push(new Paragraph({ children: [new PageBreak()] }));
    }
  });

  const footerRuns: TextRun[] = [
    new TextRun({
      text: "U3M OCR Degitizer App",
      size: 16,
      sizeComplexScript: 16,
      color: "666666",
    }),
  ];
  if (fmt.includeDateTimeFooter) {
    footerRuns.push(
      new TextRun({
        text: `  |  ${new Date().toISOString().slice(0, 16).replace("T", " ")}`,
        size: 16,
        sizeComplexScript: 16,
        color: "666666",
      })
    );
  }
  if (fmt.autoNumberPages && !hasExistingPageNumbers) {
    footerRuns.push(
      new TextRun({
        text: "  |  ",
        size: 16,
        sizeComplexScript: 16,
        color: "666666",
      }),
      new TextRun({
        children: [PageNumber.CURRENT],
        size: 16,
        sizeComplexScript: 16,
        color: "666666",
      })
    );
  }

  const hasHeader =
    fmt.headerMode !== "none" &&
    fmt.headerMode !== undefined &&
    Boolean(fmt.headerText && fmt.headerText.trim().length > 0);
  const headerObj = hasHeader
    ? new Header({
        children: [
          new Paragraph({
            alignment: AlignmentType.CENTER,
            children: buildTextRuns(
              fmt.headerText!.trim(),
              "rtl",
              fontFamily,
              arabicLocale,
              20,
              true,
              false,
              false,
              "0F4C5C"
            ),
          }),
        ],
      })
    : undefined;

  const mandatoryFooterObj = new Footer({
    children: [
      new Paragraph({
        alignment: AlignmentType.CENTER,
        children: footerRuns,
      }),
    ],
  });

  const firstPageHeaderOnly = hasHeader && fmt.headerMode === "firstPageOnly";

  const doc = new Document({
    creator: "U3M OCR Degitizer App",
    title: payload.title,
    sections: [
      {
        properties: {
          titlePage: firstPageHeaderOnly,
          page: {
            size: {
              width: pageWidthTwips,
              height: pageHeightTwips,
              orientation: isLandscape
                ? PageOrientation.LANDSCAPE
                : PageOrientation.PORTRAIT,
            },
            borders: fmt.addPageBorder
              ? {
                  pageBorderTop: { style: BorderStyle.SINGLE, size: 12, space: 24, color: "0F4C5C" },
                  pageBorderBottom: { style: BorderStyle.SINGLE, size: 12, space: 24, color: "0F4C5C" },
                  pageBorderLeft: { style: BorderStyle.SINGLE, size: 12, space: 24, color: "0F4C5C" },
                  pageBorderRight: { style: BorderStyle.SINGLE, size: 12, space: 24, color: "0F4C5C" },
                }
              : undefined,
            margin: isExact
              ? { top: 0, right: 0, bottom: bottomMarginTwips, left: 0, footer: footerTwips }
              : {
                  top: marginTwips,
                  right: marginTwips,
                  bottom: bottomMarginTwips,
                  left: marginTwips,
                  footer: footerTwips,
                },
          },
        },
        headers: headerObj
          ? firstPageHeaderOnly
            ? { first: headerObj }
            : { default: headerObj }
          : undefined,
        footers: firstPageHeaderOnly
          ? { default: mandatoryFooterObj, first: mandatoryFooterObj }
          : { default: mandatoryFooterObj },
        children,
      },
    ],
  });

  return Packer.toBuffer(doc);
}

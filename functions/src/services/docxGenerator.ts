import {
  AlignmentType,
  BorderStyle,
  Document,
  FrameAnchorType,
  HeadingLevel,
  Packer,
  PageBreak,
  Paragraph,
  Table,
  TableCell,
  TableRow,
  TextRun,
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

export interface ExportDocxPayload {
  title: string;
  mode: "flow" | "exactPosition";
  preserveLineBreaks: boolean;
  arabicFontFamily: string;
  arabicLocale: string;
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
  strike: boolean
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
  const isExact = payload.mode === "exactPosition";
  const firstPage = payload.pages[0];
  const pageWidthTwips = Math.round(
    (firstPage?.physicalWidthMm || 210) * MM_TO_TWIPS
  );
  const pageHeightTwips = Math.round(
    (firstPage?.physicalHeightMm || 297) * MM_TO_TWIPS
  );
  const children: (Paragraph | Table)[] = [];

  payload.pages.forEach((page, pageIndex) => {
    const pw = Math.round((page.physicalWidthMm || 210) * MM_TO_TWIPS);
    const ph = Math.round((page.physicalHeightMm || 297) * MM_TO_TWIPS);

    for (const block of page.blocks || []) {
      const isRtl = block.direction === "rtl";

      if (block.type === "table" && block.tableData) {
        children.push(buildTable(block.tableData, fontFamily, arabicLocale));
        continue;
      }

      const sizeHalfPt = fontHalfPoints(block);
      const isHeading = block.type === "heading";
      const lineTexts = payload.preserveLineBreaks
        ? (block.lines || []).map((l) => l.text)
        : [(block.lines || []).map((l) => l.text).join(" ")];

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
              false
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
            alignment: mapAlignment(block.alignment, isRtl),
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
              hasStrike
            ),
          })
        );
      });
    }

    if (pageIndex < payload.pages.length - 1) {
      children.push(new Paragraph({ children: [new PageBreak()] }));
    }
  });

  const doc = new Document({
    creator: "u3 raqmi رقمى",
    title: payload.title,
    sections: [
      {
        properties: {
          page: {
            size: {
              width: pageWidthTwips,
              height: pageHeightTwips,
            },
            margin: isExact
              ? { top: 0, right: 0, bottom: 0, left: 0 }
              : {
                  top: Math.round((firstPage?.margins?.top ?? 0.06) * pageHeightTwips),
                  bottom: Math.round((firstPage?.margins?.bottom ?? 0.06) * pageHeightTwips),
                  left: Math.round((firstPage?.margins?.left ?? 0.06) * pageWidthTwips),
                  right: Math.round((firstPage?.margins?.right ?? 0.06) * pageWidthTwips),
                },
          },
        },
        children,
      },
    ],
  });

  return Packer.toBuffer(doc);
}

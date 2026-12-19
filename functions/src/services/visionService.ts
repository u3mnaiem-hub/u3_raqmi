import vision from "@google-cloud/vision";

export interface VisionWord {
  text: string;
  box: { left: number; top: number; right: number; bottom: number };
  confidence: number;
}

export async function runCloudVisionVerify(
  imageBase64: string
): Promise<{ fullText: string; lineCount: number; words: VisionWord[] }> {
  const client = new vision.ImageAnnotatorClient();
  const [result] = await client.documentTextDetection({
    image: { content: Buffer.from(imageBase64, "base64") },
    imageContext: { languageHints: ["ar", "en"] },
  });

  const fullAnnotation = result.fullTextAnnotation;
  const fullText = fullAnnotation?.text || "";
  const words: VisionWord[] = [];
  let lineCount = 0;

  for (const page of fullAnnotation?.pages || []) {
    const pw = page.width || 1;
    const ph = page.height || 1;
    for (const block of page.blocks || []) {
      for (const paragraph of block.paragraphs || []) {
        lineCount += 1;
        for (const word of paragraph.words || []) {
          const text = (word.symbols || []).map((s) => s.text || "").join("");
          const verts = word.boundingBox?.vertices || [];
          const xs = verts.map((v) => (v.x || 0) / pw);
          const ys = verts.map((v) => (v.y || 0) / ph);
          if (xs.length > 0 && ys.length > 0) {
            words.push({
              text,
              box: {
                left: Math.max(0, Math.min(...xs)),
                top: Math.max(0, Math.min(...ys)),
                right: Math.min(1, Math.max(...xs)),
                bottom: Math.min(1, Math.max(...ys)),
              },
              confidence: word.confidence ?? 0.7,
            });
          }
        }
      }
    }
  }

  return { fullText, lineCount, words };
}

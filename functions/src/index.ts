import { onRequest } from "firebase-functions/v2/https";
import { generateDocxBuffer, ExportDocxPayload } from "./services/docxGenerator";
import { runGeminiOcr } from "./services/geminiService";
import { runCloudVisionVerify } from "./services/visionService";

export const ocrPass1 = onRequest(
  { timeoutSeconds: 120, memory: "512MiB" },
  async (req, res) => {
    try {
      const apiKeyOverride = req.header("X-Gemini-Api-Key") || undefined;
      const layout = await runGeminiOcr({
        imageBase64: req.body.imageBase64,
        mimeType: req.body.mimeType,
        modelId: req.body.modelId,
        prompt: req.body.prompt,
        apiKeyOverride,
      });
      res.status(200).json({ layout });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : "OCR Pass 1 failed";
      res.status(500).json({ error: message });
    }
  }
);

export const ocrPass2 = onRequest(
  { timeoutSeconds: 120, memory: "512MiB" },
  async (req, res) => {
    try {
      const apiKeyOverride = req.header("X-Gemini-Api-Key") || undefined;
      const layout = await runGeminiOcr({
        imageBase64: req.body.imageBase64,
        mimeType: req.body.mimeType,
        modelId: req.body.modelId,
        prompt: req.body.prompt,
        apiKeyOverride,
      });
      res.status(200).json({ layout });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : "OCR Pass 2 failed";
      res.status(500).json({ error: message });
    }
  }
);

export const visionVerify = onRequest(
  { timeoutSeconds: 90, memory: "512MiB" },
  async (req, res) => {
    try {
      const result = await runCloudVisionVerify(req.body.imageBase64);
      res.status(200).json(result);
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : "Vision verify failed";
      res.status(500).json({ error: message });
    }
  }
);

export const exportDocx = onRequest(
  { timeoutSeconds: 90, memory: "512MiB" },
  async (req, res) => {
    try {
      const payload = req.body as ExportDocxPayload;
      const buffer = await generateDocxBuffer(payload);
      res.setHeader(
        "Content-Type",
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
      );
      res.setHeader(
        "Content-Disposition",
        `attachment; filename="u3-raqmi-export.docx"`
      );
      res.status(200).send(buffer);
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : "DOCX export failed";
      res.status(500).json({ error: message });
    }
  }
);

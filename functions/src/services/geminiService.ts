import { GoogleGenerativeAI } from "@google/generative-ai";

export interface GeminiOcrRequest {
  imageBase64: string;
  mimeType?: string;
  modelId?: string;
  prompt: string;
  apiKeyOverride?: string;
}

export async function runGeminiOcr(req: GeminiOcrRequest): Promise<unknown> {
  const apiKey = req.apiKeyOverride || process.env.GEMINI_API_KEY;
  if (!apiKey) {
    throw new Error(
      "Missing GEMINI_API_KEY secret on backend and no BYO X-Gemini-Api-Key header provided."
    );
  }

  const modelId = req.modelId || process.env.DEFAULT_GEMINI_MODEL || "gemini-3.5-flash";
  const genAI = new GoogleGenerativeAI(apiKey);
  const model = genAI.getGenerativeModel({
    model: modelId,
    generationConfig: {
      temperature: 0,
      responseMimeType: "application/json",
    },
  });

  const result = await model.generateContent([
    { text: req.prompt },
    {
      inlineData: {
        data: req.imageBase64,
        mimeType: req.mimeType || "image/jpeg",
      },
    },
  ]);

  const rawText = result.response.text();
  return JSON.parse(rawText);
}

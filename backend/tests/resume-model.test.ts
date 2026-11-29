import { describe, expect, it } from "vitest";
import { pickGraderModel } from "../src/services/resume";

describe("resume grader model choice", () => {
  it("never pairs a model with the wrong provider (regression: Gemini id sent to Groq → 404 → 500)", () => {
    // The live list today: Gemini first, Groq after, and llama-3.3-70b retired.
    const models = [
      { id: "gemini-3.8-flash", provider: "free-gemini" },
      { id: "openai/gpt-oss-120b", provider: "free" },
      { id: "qwen/qwen3.8-27b", provider: "free" },
    ];
    expect(pickGraderModel(models)).toEqual({ id: "openai/gpt-oss-120b", provider: "free" });
  });

  it("falls back to any Groq model, then to whatever exists", () => {
    expect(pickGraderModel([{ id: "gemini-x", provider: "free-gemini" }, { id: "some-groq", provider: "free" }])).toEqual({ id: "some-groq", provider: "free" });
    expect(pickGraderModel([{ id: "gemini-x", provider: "free-gemini" }])).toEqual({ id: "gemini-x", provider: "free-gemini" });
    expect(pickGraderModel([])).toBeUndefined();
  });
});

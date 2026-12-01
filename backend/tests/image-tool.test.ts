import { describe, expect, it } from "vitest";
import { imagePrompt, ruleDecision } from "../src/services/tools";

const opts = { hasHistory: false, searchMode: "auto" as const };

describe("image generation tool", () => {
  it("detects image requests and extracts the prompt", () => {
    expect(ruleDecision("create an image of a red fox in the snow", opts)).toMatchObject({ tool: "image", query: "a red fox in the snow" });
    expect(ruleDecision("Please generate a logo for my coffee shop", opts)).toMatchObject({ tool: "image" });
    expect(ruleDecision("draw a cat wearing sunglasses", opts)).toMatchObject({ tool: "image", query: "cat wearing sunglasses" });
    expect(imagePrompt("make me a picture of a sunset over mountains.")).toBe("a sunset over mountains");
  });
  it("leaves normal questions alone", () => {
    expect(ruleDecision("how do I resize an image in python?", opts)).not.toMatchObject({ tool: "image" });
    expect(ruleDecision("explain this error", opts)).not.toMatchObject({ tool: "image" });
  });
});

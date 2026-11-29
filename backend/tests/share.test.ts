import { writeFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { app } from "../src/index";
import { renderSharePage, type SharedChat } from "../src/routes/share";

const env = { BETTER_AUTH_URL: "https://rabbit-ai-api.onrender.com/", ANDROID_PACKAGE: "com.rabbitai.app", APP_DOWNLOAD_URL: "https://play.google.com/store/apps/details?id=com.rabbitai.app" };
const chat: SharedChat = {
  title: "RDJ biography <script>",
  provider: "free-gemini",
  model: "gemini-3.8-flash",
  sharedAt: new Date("2026-11-29T10:00:00Z"),
  sharedBy: "Charan",
  messages: [
    { id: "1", role: "user", content: "Tell me about Robert Downey Jr. in 3 points", model: null, createdAt: new Date() },
    { id: "2", role: "assistant", content: "**Robert Downey Jr.** is an American actor.\n\n- Iron Man in the MCU\n- Oscar for *Oppenheimer* (2024)\n- Started acting at age 5\n\n```python\nprint('I am Iron Man')\n```", model: "gemini-3.8-flash", createdAt: new Date() },
    { id: "3", role: "user", content: "<img src=x onerror=alert(1)> thanks!", model: null, createdAt: new Date() },
  ],
};

describe("shared chat web page", () => {
  const html = renderSharePage(chat, "AbCdEfGhIjKlMnOp", env);

  it("renders a chat thread and escapes everything user-controlled", () => {
    expect(html).toContain('class="msg user"');
    expect(html).toContain('class="msg ai"');
    expect(html).toContain("<strong>Robert Downey Jr.</strong>");
    expect(html).not.toContain("<script>alert");
    expect(html).not.toContain("<img src=x");
    expect(html).toContain("RDJ biography &lt;script&gt;");
    expect(html).toContain("Shared by <b>Charan</b>");
  });

  it("hands off to the app: custom scheme, Android intent with fallback, and continue CTA", () => {
    expect(html).toContain('href="rabbitai://open/s/AbCdEfGhIjKlMnOp"');
    expect(html).toContain("intent://open/s/AbCdEfGhIjKlMnOp#Intent;scheme=rabbitai;package=com.rabbitai.app;S.browser_fallback_url=https%3A%2F%2Fplay.google.com");
    expect(html).toContain("Continue in app");
    expect(html).toContain("Get the app");
  });

  it("has link-preview tags", () => {
    expect(html).toContain('<meta property="og:title" content="RDJ biography &lt;script&gt;">');
    expect(html).toContain('og:url" content="https://rabbit-ai-api.onrender.com/s/AbCdEfGhIjKlMnOp"');
    expect(html).toContain("Charan shared a chat with Rabbit AI: “Tell me about Robert Downey Jr. in 3 points”");
  });

  it("shows a friendly page for missing links", () => {
    expect(renderSharePage(null, "x", env)).toContain("This link isn’t available");
  });

  // Saved for a visual check in a real browser, only when asked (SHARE_PREVIEW_DIR=<folder>).
  if (process.env.SHARE_PREVIEW_DIR) writeFileSync(`${process.env.SHARE_PREVIEW_DIR}/share-preview.html`, html);
});

describe("Android App Links", () => {
  const base = {
    APP_ENV: "test", APP_URL: "http://x", BETTER_AUTH_URL: "http://x", BETTER_AUTH_SECRET: "s".repeat(32), ALLOWED_ORIGINS: "",
    DATABASE_URL: "postgresql://u:p@localhost/db", KEY_ENCRYPTION_SECRET: btoa("k".repeat(32)),
  };

  it("publishes assetlinks.json with the app's fingerprints", async () => {
    const res = await app.request("/.well-known/assetlinks.json", {}, { ...base, ANDROID_CERT_SHA256: "be:af:82, AA:BB" });
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual([{
      relation: ["delegate_permission/common.handle_all_urls"],
      target: { namespace: "android_app", package_name: "com.rabbitai.app", sha256_cert_fingerprints: ["BE:AF:82", "AA:BB"] },
    }]);
  });

  it("publishes nothing until a fingerprint is configured", async () => {
    const res = await app.request("/.well-known/assetlinks.json", {}, base);
    expect(await res.json()).toEqual([]);
  });
});

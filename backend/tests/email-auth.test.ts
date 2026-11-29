import { betterAuth } from "better-auth";
import { memoryAdapter } from "better-auth/adapters/memory";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { authOptions } from "../src/auth";
import type { Env } from "../src/env";
import { otpEmail, updateEmail, welcomeEmail } from "../src/lib/email-templates";
import { checkUnsubscribeToken, unsubscribeToken } from "../src/services/email-prefs";

const env = {
  APP_ENV: "production", APP_URL: "https://app.example.com", BETTER_AUTH_URL: "http://localhost:8787", BETTER_AUTH_SECRET: "s".repeat(40),
  ALLOWED_ORIGINS: "", DATABASE_URL: "", KEY_ENCRYPTION_SECRET: btoa("k".repeat(32)), RESEND_API_KEY: "re_test", EMAIL_FROM: "Rabbit AI <hi@example.com>",
  EMAIL_VERIFICATION: "required",
} as Env;

interface Sent { to: string[]; subject: string; html: string; text?: string; from: string }
type Json = { token?: string | null; code?: string; user?: { emailVerified?: boolean } };

const makeAuth = () => betterAuth({ ...authOptions(env), rateLimit: { enabled: false }, database: memoryAdapter({ user: [], session: [], account: [], verification: [] }) });

describe("sign-up with email OTP, welcome email (real Better Auth config, in-memory DB)", () => {
  let sent: Sent[];
  let auth: ReturnType<typeof makeAuth>;

  beforeEach(() => {
    sent = [];
    vi.stubGlobal("fetch", vi.fn(async (url: string, init: RequestInit) => {
      if (String(url).startsWith("https://api.resend.com/emails")) {
        expect((init.headers as Record<string, string>).Authorization).toBe("Bearer re_test");
        sent.push(JSON.parse(String(init.body)));
        return new Response(JSON.stringify({ id: "x" }), { status: 200 });
      }
      throw new Error(`unexpected fetch ${url}`);
    }));
    auth = makeAuth();
  });
  afterEach(() => vi.unstubAllGlobals());

  const call = (path: string, body: unknown) =>
    auth.handler(new Request(`http://localhost:8787/api/auth${path}`, { method: "POST", headers: { "Content-Type": "application/json", Origin: "http://localhost:8787" }, body: JSON.stringify(body) }));
  const lastCode = () => {
    const m = [...sent].reverse().find((e) => / is your Rabbit AI code$/.test(e.subject));
    return m!.subject.slice(0, 6);
  };

  it("withholds the session until the code is confirmed, then signs in and welcomes", async () => {
    const signUp = await call("/sign-up/email", { name: "Ada Lovelace", email: "ada@example.com", password: "correct-horse-9" });
    expect(signUp.status).toBe(200);
    expect(((await signUp.json()) as Json).token).toBeNull(); // no session yet
    expect(sent).toHaveLength(1);
    expect(sent[0]!.to).toEqual(["ada@example.com"]);
    expect(sent[0]!.from).toBe("Rabbit AI <hi@example.com>");
    expect(sent[0]!.subject).toMatch(/^\d{6} is your Rabbit AI code$/);
    expect(sent[0]!.text).toContain(lastCode());

    // Signing in before verifying is refused and sends a fresh code.
    const early = await call("/sign-in/email", { email: "ada@example.com", password: "correct-horse-9" });
    expect(early.status).toBe(403);
    expect(((await early.json()) as Json).code).toBe("EMAIL_NOT_VERIFIED");
    expect(sent).toHaveLength(2);

    const wrong = await call("/email-otp/verify-email", { email: "ada@example.com", otp: lastCode() === "000000" ? "111111" : "000000" });
    expect(wrong.status).toBe(400);

    const ok = await call("/email-otp/verify-email", { email: "ada@example.com", otp: lastCode() });
    expect(ok.status).toBe(200);
    const verified = (await ok.json()) as Json;
    expect(typeof verified.token).toBe("string"); // signed in straight away
    expect(verified.user?.emailVerified).toBe(true);
    const welcome = sent.find((e) => e.subject.startsWith("Welcome to Rabbit AI"));
    expect(welcome?.to).toEqual(["ada@example.com"]);
    expect(welcome?.html).toContain("Welcome, Ada!");

    const later = await call("/sign-in/email", { email: "ada@example.com", password: "correct-horse-9" });
    expect(later.status).toBe(200);
  });

  it("can resend the code, and a code works only once", async () => {
    await call("/sign-up/email", { name: "Bo", email: "bo@example.com", password: "correct-horse-9" });
    const resend = await call("/email-otp/send-verification-otp", { email: "bo@example.com", type: "email-verification" });
    expect(resend.status).toBe(200);
    expect(sent).toHaveLength(2);
    const code = lastCode();
    expect((await call("/email-otp/verify-email", { email: "bo@example.com", otp: code })).status).toBe(200);
    expect((await call("/email-otp/verify-email", { email: "bo@example.com", otp: code })).status).toBe(400);
  });

  it("welcomes already-verified accounts (Google) immediately, without a code", async () => {
    const ctx = await auth.$context;
    await (ctx.internalAdapter.createUser as (u: Record<string, unknown>) => Promise<unknown>)({ email: "g@example.com", name: "Grace Hopper", emailVerified: true });
    expect(sent.map((e) => e.subject)).toEqual(["Welcome to Rabbit AI 🐰"]);
  });

  it("does not let OTP create accounts (sign-up must go through the password form)", async () => {
    const r = await call("/email-otp/send-verification-otp", { email: "nobody@example.com", type: "sign-in" });
    const v = await call("/sign-in/email-otp", { email: "nobody@example.com", otp: "123456" });
    expect([200, 400, 403]).toContain(r.status);
    expect(v.status).not.toBe(200);
  });
});

describe("email templates", () => {
  it("escapes user-controlled text", () => {
    const w = welcomeEmail("<script>alert(1)</script>", "https://app.example.com");
    expect(w.html).not.toContain("<script>");
    const u = updateEmail("New <b>thing</b>", "Hello\n\n- one\n- <i>two</i>", { name: "X", unsubscribeUrl: "https://x/u?a=1&b=2" });
    expect(u.html).toContain("New &lt;b&gt;thing&lt;/b&gt;");
    expect(u.html).toContain("<li style=\"margin:0 0 4px\">&lt;i&gt;two&lt;/i&gt;</li>");
    expect(u.html).toContain("https://x/u?a=1&amp;b=2");
    expect(u.text).toContain("Unsubscribe from updates: https://x/u?a=1&b=2");
  });

  it("puts the code in the subject, body and text", () => {
    const m = otpEmail("482913", "email-verification");
    expect(m.subject).toBe("482913 is your Rabbit AI code");
    expect(m.text).toContain("482913");
    for (const d of "482913") expect(m.html).toContain(`>${d}</td>`);
  });
});

describe("unsubscribe tokens", () => {
  it("only validate for the user they were made for", async () => {
    const t = await unsubscribeToken("secret", "user-1");
    expect(await checkUnsubscribeToken("secret", "user-1", t)).toBe(true);
    expect(await checkUnsubscribeToken("secret", "user-2", t)).toBe(false);
    expect(await checkUnsubscribeToken("other", "user-1", t)).toBe(false);
  });
});

describe("code email delivery status", () => {
  it("records a refused delivery with an actionable reason", async () => {
    const { recordDelivery, deliveryStatus } = await import("../src/lib/email-delivery");
    const { EmailError } = await import("../src/lib/email");
    expect(deliveryStatus("x@srmap.edu.in")).toEqual({ status: "unknown" });
    recordDelivery("X@srmap.edu.in", { ok: false, error: new EmailError(403, "Email provider returned 403: You can only send testing emails to your own email address (me@gmail.com).") });
    const s = deliveryStatus("x@srmap.edu.in");
    expect(s.status).toBe("failed");
    expect(s.reason).toMatch(/test mode/);
    expect(s.reason).not.toContain("me@gmail.com"); // never leak the account owner's address
    recordDelivery("x@srmap.edu.in", { ok: true });
    expect(deliveryStatus("x@srmap.edu.in")).toEqual({ status: "sent" });
  });
});

describe("with email verification off (default)", () => {
  it("signs up straight into a session, sends no code, and lets unverified accounts sign in", async () => {
    const sent: { subject: string }[] = [];
    const { vi } = await import("vitest");
    vi.stubGlobal("fetch", vi.fn(async (_url: string, init: RequestInit) => {
      sent.push(JSON.parse(String(init.body)));
      return new Response(JSON.stringify({ id: "x" }), { status: 200 });
    }));
    try {
      const off = { ...env, EMAIL_VERIFICATION: undefined } as Env;
      const auth = betterAuth({ ...authOptions(off), rateLimit: { enabled: false }, database: memoryAdapter({ user: [], session: [], account: [], verification: [] }) });
      const call = (path: string, body: unknown) =>
        auth.handler(new Request(`http://localhost:8787/api/auth${path}`, { method: "POST", headers: { "Content-Type": "application/json", Origin: "http://localhost:8787" }, body: JSON.stringify(body) }));
      const up = await call("/sign-up/email", { name: "Cy", email: "cy@example.com", password: "correct-horse-9" });
      expect(up.status).toBe(200);
      expect(typeof ((await up.json()) as { token?: string }).token).toBe("string");
      expect(sent.map((m) => m.subject)).toEqual(["Welcome to Rabbit AI 🐰"]); // welcome only, no code
      expect((await call("/sign-in/email", { email: "cy@example.com", password: "correct-horse-9" })).status).toBe(200);
    } finally {
      vi.unstubAllGlobals();
    }
  });
});

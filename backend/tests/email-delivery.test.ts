import { describe, expect, it } from "vitest";
import type { Env } from "../src/env";
import { EmailError, deliver } from "../src/lib/email";

const env = { APP_ENV: "production" } as Env;
const msg = { to: "a@example.com", subject: "123456 is your code", html: "<p>x</p>" };
const noSleep = async () => {};

/** A fake provider that fails with the given errors, then succeeds. */
function provider(name: "smtp" | "resend", failures: unknown[], log: string[]) {
  return {
    name,
    send: async () => {
      log.push(name);
      const f = failures.shift();
      if (f) throw f;
    },
  };
}

describe("code email delivery strategy", () => {
  it("sends with the first provider when it works", async () => {
    const log: string[] = [];
    const r = await deliver(env, msg, undefined, { sleep: noSleep, list: [provider("smtp", [], log), provider("resend", [], log)] });
    expect(r).toMatchObject({ provider: "smtp", attempts: 1 });
    expect(log).toEqual(["smtp"]);
  });

  it("retries a transient failure once on the same provider", async () => {
    const log: string[] = [];
    const r = await deliver(env, msg, undefined, { sleep: noSleep, list: [provider("smtp", [new EmailError(504, "timeout")], log), provider("resend", [], log)] });
    expect(r).toMatchObject({ provider: "smtp", attempts: 2 });
    expect(log).toEqual(["smtp", "smtp"]);
  });

  it("falls back to the next provider when the first keeps failing", async () => {
    const log: string[] = [];
    const r = await deliver(env, msg, undefined, {
      sleep: noSleep,
      list: [provider("smtp", [new EmailError(504, "t1"), new EmailError(504, "t2")], log), provider("resend", [], log)],
    });
    expect(r).toMatchObject({ provider: "resend", attempts: 3 });
    expect(log).toEqual(["smtp", "smtp", "resend"]);
  });

  it("doesn't waste a retry on a permanent error (wrong password): straight to the fallback", async () => {
    const log: string[] = [];
    const r = await deliver(env, msg, undefined, { sleep: noSleep, list: [provider("smtp", [new EmailError(401, "535 bad credentials")], log), provider("resend", [], log)] });
    expect(r.provider).toBe("resend");
    expect(log).toEqual(["smtp", "resend"]);
  });

  it("throws the last error when every provider fails", async () => {
    const log: string[] = [];
    await expect(deliver(env, msg, undefined, {
      sleep: noSleep,
      list: [provider("smtp", [new EmailError(401, "bad")], log), provider("resend", [new EmailError(403, "test mode")], log)],
    })).rejects.toMatchObject({ status: 403 });
  });

  it("gives up on an attempt that hangs (deadline), then falls back", async () => {
    const log: string[] = [];
    const hang = { name: "smtp" as const, send: () => { log.push("smtp"); return new Promise<never>(() => {}); } };
    const started = Date.now();
    const r = await deliver(env, msg, undefined, { sleep: noSleep, list: [hang, provider("resend", [], log)] });
    expect(r.provider).toBe("resend");
    expect(log).toEqual(["smtp", "smtp", "resend"]); // hung twice (deadline each), then fallback
    expect(Date.now() - started).toBeLessThan(30_000);
  }, 40_000);
});

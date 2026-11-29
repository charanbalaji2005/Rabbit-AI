import { describe, expect, it } from "vitest";
import {
  REDACTED, adminPasswordProblem, base32Decode, base32Encode, displayValue, hashAdminPassword, hotp, isRowTypedColumn, isSecretColumn,
  looksSecret, readPending, signPending, sqlProblem, verifyAdminPassword, verifyTotp,
} from "../src/lib/admin-security";
import { app } from "../src/index";

const enc = new TextEncoder();

describe("TOTP", () => {
  // RFC 4226 Appendix D test vectors (secret "12345678901234567890").
  it("matches the RFC 4226 HOTP vectors", async () => {
    const secret = enc.encode("12345678901234567890");
    const expected = ["755224", "287082", "359152", "969429", "338314", "254676", "287922", "162583", "399871", "520489"];
    for (let i = 0; i < expected.length; i++) expect(await hotp(secret, i)).toBe(expected[i]);
  });

  it("round-trips base32", () => {
    const bytes = crypto.getRandomValues(new Uint8Array(20));
    expect(base32Decode(base32Encode(bytes))).toEqual(bytes);
  });

  it("accepts the current code, ±1 step, and rejects replays and junk", async () => {
    const b32 = base32Encode(enc.encode("12345678901234567890"));
    const now = 1_800_000_000_000;
    const step = Math.floor(now / 1000 / 30);
    const code = await hotp(base32Decode(b32), step);
    expect(await verifyTotp(b32, code, 0, now)).toBe(step);
    expect(await verifyTotp(b32, await hotp(base32Decode(b32), step - 1), 0, now)).toBe(step - 1);
    expect(await verifyTotp(b32, code, step, now)).toBeNull(); // already used
    expect(await verifyTotp(b32, await hotp(base32Decode(b32), step - 3), 0, now)).toBeNull(); // too old
    expect(await verifyTotp(b32, "12ab56", 0, now)).toBeNull();
  });
});

describe("admin password", () => {
  it("hashes and verifies with PBKDF2", async () => {
    const h = await hashAdminPassword("Correct-Horse-9-Battery");
    expect(h.startsWith("pbkdf2$")).toBe(true);
    expect(await verifyAdminPassword("Correct-Horse-9-Battery", h)).toBe(true);
    expect(await verifyAdminPassword("correct-horse-9-battery", h)).toBe(false);
    expect(await verifyAdminPassword("anything", null)).toBe(false);
  });

  it("enforces the policy", () => {
    expect(adminPasswordProblem("short1A!", "a@b.co")).toMatch(/12/);
    expect(adminPasswordProblem("alllowercaseletters", "a@b.co")).toMatch(/three/);
    expect(adminPasswordProblem("Neelampalli-2026!", "neelampalli@x.com")).toMatch(/email/);
    expect(adminPasswordProblem("Admin-Password-2026", "x@y.com")).toMatch(/guess/);
    expect(adminPasswordProblem("Tangerine-Orbit-77", "x@y.com")).toBeNull();
  });
});

describe("pending tokens", () => {
  it("verifies a genuine token and rejects tampering", async () => {
    const t = await signPending({ uid: "u1", stage: "totp", ua: "h" }, "secret");
    expect((await readPending(t, "secret"))?.uid).toBe("u1");
    expect(await readPending(t, "other-secret")).toBeNull();
    const [body, sig] = t.split(".");
    const forged = btoa(JSON.stringify({ uid: "admin", stage: "totp", ua: "h", exp: 9e9, n: "x" })).replace(/=+$/, "");
    expect(await readPending(`${forged}.${sig}`, "secret")).toBeNull();
    expect(await readPending(`${body}.`, "secret")).toBeNull();
  });

  it("expires", async () => {
    const t = await signPending({ uid: "u1", stage: "totp", ua: "h" }, "s", -1);
    expect(await readPending(t, "s")).toBeNull();
  });
});

describe("SQL console guard", () => {
  const ok = [
    "select count(*) from \"user\"",
    "SELECT id, email FROM \"user\" ORDER BY created_at DESC LIMIT 10;",
    "with x as (select 1 as n) select * from x",
    "explain select * from messages",
    "select 'drop table x' as text_literal",
    "select * from account", // allowed: secret columns are redacted by name in the result
  ];
  for (const q of ok) it(`allows: ${q}`, () => expect(sqlProblem(q)).toBeNull());

  const blocked = [
    "delete from \"user\"",
    "update \"user\" set role = 'owner'",
    "select 1; drop table \"user\"",
    "with d as (delete from session returning *) select * from d",
    "insert into app_settings values ('x', '1')",
    "select pg_sleep(10)",
    "select pg_read_file('/etc/passwd')",
    "select * into newtable from \"user\"",
    "select * from \"user\" for update",
    "explain analyze delete from session",
    "select set_config('role', 'x', false)",
    "copy \"user\" to stdout",
    "select password from account",
    "select password as x from account",
    "select \"password\" from account",
    "select token from session",
    "select ciphertext from provider_keys",
    "select row_to_json(a) from account a",
    "select a::text from account a",
    "select cast(a as text) from account a",
    "select json_agg(s) from session s",
    "select string_agg(email, ',') from \"user\"",
    "do $$ begin perform 1; end $$",
    "vacuum",
    "",
  ];
  for (const q of blocked) it(`blocks: ${q || "(empty)"}`, () => expect(sqlProblem(q)).not.toBeNull());
});

describe("redaction", () => {
  it("flags secret columns", () => {
    for (const col of ["password", "token", "access_token", "ciphertext", "iv", "key_hash", "token_hash", "chat_lock_hash", "chat_lock_salt", "secret_ciphertext", "password_hash", "recovery_hashes", "value"]) {
      expect(isSecretColumn(col), col).toBe(true);
    }
    for (const col of ["id", "email", "name", "created_at", "provider", "key_hint", "role"]) expect(isSecretColumn(col), col).toBe(false);
  });

  it("redacts and trims display values", () => {
    expect(displayValue("password", "hunter2")).toBe(REDACTED);
    expect(displayValue("embedding", [0.1, 0.2])).toBe("[embedding hidden]");
    expect(String(displayValue("content", "x".repeat(400))).length).toBeLessThanOrEqual(301);
    expect(displayValue("count", 3)).toBe(3);
  });

  it("catches whole-row and secret-looking JSON results", () => {
    expect(isRowTypedColumn(2249)).toBe(true);
    expect(isRowTypedColumn(16500)).toBe(true);
    expect(isRowTypedColumn(25)).toBe(false);
    expect(looksSecret({ id: 1, password: "x" })).toBe(true);
    expect(looksSecret('{"token": "abc"}')).toBe(true);
    expect(looksSecret({ id: 1, email: "a@b.c" })).toBe(false);
  });
});

describe("admin API gate", () => {
  const env = (over: Record<string, string> = {}) => ({
    APP_ENV: "test", APP_URL: "http://x", BETTER_AUTH_URL: "http://x", BETTER_AUTH_SECRET: "s".repeat(32), ALLOWED_ORIGINS: "",
    DATABASE_URL: "postgresql://u:p@localhost/db", KEY_ENCRYPTION_SECRET: btoa("k".repeat(32)), ...over,
  });

  it("is invisible (404) unless ADMIN_ENABLED=true", async () => {
    const res = await app.request("/admin/api/auth/me", {}, env());
    expect(res.status).toBe(404);
  });

  it("requires an admin token, and never caches", async () => {
    const res = await app.request("/admin/api/users", {}, env({ ADMIN_ENABLED: "true" }));
    expect(res.status).toBe(401);
    expect(res.headers.get("cache-control")).toContain("no-store");
    const bad = await app.request("/admin/api/users", { headers: { Authorization: "Bearer some-app-session-token" } }, env({ ADMIN_ENABLED: "true" }));
    expect(bad.status).toBe(401);
  });

  it("honours the IP allowlist", async () => {
    const res = await app.request("/admin/api/auth/login", { method: "POST", headers: { "x-forwarded-for": "9.9.9.9" } }, env({ ADMIN_ENABLED: "true", ADMIN_IP_ALLOWLIST: "1.2.3.4" }));
    expect(res.status).toBe(404);
  });

  it("only allows ADMIN_ORIGINS in CORS", async () => {
    const pre = (origin: string) => app.request("/admin/api/auth/login", { method: "OPTIONS", headers: { Origin: origin, "Access-Control-Request-Method": "POST" } },
      env({ ADMIN_ENABLED: "true", ADMIN_ORIGINS: "https://admin.example.com" }));
    expect((await pre("https://admin.example.com")).headers.get("access-control-allow-origin")).toBe("https://admin.example.com");
    expect((await pre("https://evil.example.com")).headers.get("access-control-allow-origin")).toBeNull();
  });
});

describe("client IP for rate limits and admin allowlist", () => {
  it("trusts proxy-set headers only, never a client-supplied X-Forwarded-For", async () => {
    const { clientIp } = await import("../src/lib/admin-security");
    const { authIpHeaders } = await import("../src/auth");
    expect(clientIp(new Headers({ "cf-connecting-ip": "1.2.3.4", "x-forwarded-for": "6.6.6.6" }))).toBe("1.2.3.4");
    expect(clientIp(new Headers({ "x-forwarded-for": "6.6.6.6, 10.0.0.1" }))).toBe("unknown");
    expect(authIpHeaders({} as never)).toEqual(["cf-connecting-ip", "true-client-ip", "x-real-ip"]);
    expect(authIpHeaders({ AUTH_IP_HEADERS: "Fly-Client-IP, x-real-ip" } as never)).toEqual(["fly-client-ip", "x-real-ip"]);
  });

  it("allowlisted admins pass when the proxy header matches", async () => {
    const base = { APP_ENV: "test", APP_URL: "http://x", BETTER_AUTH_URL: "http://x", BETTER_AUTH_SECRET: "s".repeat(32), ALLOWED_ORIGINS: "", DATABASE_URL: "postgresql://u:p@localhost/db", KEY_ENCRYPTION_SECRET: btoa("k".repeat(32)), ADMIN_ENABLED: "true", ADMIN_IP_ALLOWLIST: "1.2.3.4" };
    const spoofed = await app.request("/admin/api/users", { headers: { "x-forwarded-for": "1.2.3.4" } }, base);
    expect(spoofed.status).toBe(404); // spoofed XFF doesn't get through
    const real = await app.request("/admin/api/users", { headers: { "cf-connecting-ip": "1.2.3.4" } }, base);
    expect(real.status).toBe(401); // reaches the session check
  });
});

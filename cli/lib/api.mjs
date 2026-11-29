// HTTP helpers for the Rabbit AI server (account session API and Better Auth).
import * as config from "./config.mjs";
import { fail } from "./ui.mjs";

export class ApiError extends Error {
  constructor(status, message, code) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

async function errorFrom(res) {
  let msg = `Server error (${res.status})`;
  let code;
  try {
    const j = await res.json();
    code = j.code ?? j.error?.code;
    msg = (typeof j.error === "string" ? j.error : j.error?.message) ?? j.message ?? msg;
  } catch { /* not JSON */ }
  return new ApiError(res.status, msg, code);
}

/** Raw request against the server. Throws ApiError on non-2xx. */
export async function request(path, { method = "GET", body, token, headers = {}, signal } = {}) {
  let res;
  try {
    res = await fetch(`${config.server()}${path}`, {
      method,
      signal,
      headers: {
        Accept: "application/json",
        // Lets the admin panel label sessions created from the terminal as "CLI".
        "User-Agent": `rabbit-cli/2.0.0 (node ${process.version})`,
        ...(body !== undefined ? { "Content-Type": "application/json" } : {}),
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
        // Better Auth's CSRF check wants a trusted Origin on authenticated POSTs; the server's own is.
        ...(path.startsWith("/api/auth/") && method !== "GET" ? { Origin: config.server() } : {}),
        ...headers,
      },
      body: body !== undefined ? JSON.stringify(body) : undefined,
    });
  } catch (e) {
    if (e?.name === "AbortError") throw e;
    throw new ApiError(0, `Can’t reach ${config.server()}. Check your connection (the free server may take ~30s to wake up).`);
  }
  if (!res.ok) throw await errorFrom(res);
  return res;
}

export const json = async (path, opts) => (await request(path, opts)).json();

/** Signed-in request to the app API (/v1/...). */
export async function app(path, opts = {}) {
  const token = config.sessionToken();
  if (!token) fail("You’re not signed in. Run `rabbit login`.");
  try {
    return await request(`/v1${path}`, { ...opts, token });
  } catch (e) {
    if (e instanceof ApiError && e.status === 401) fail("Your session has expired. Run `rabbit login` again.");
    throw e;
  }
}
export const appJson = async (path, opts) => (await app(path, opts)).json();

/** Parses a text/event-stream body into {event, data} objects. */
export async function* sse(res) {
  const decoder = new TextDecoder();
  let buf = "";
  let event;
  let data = [];
  for await (const part of res.body) {
    buf += decoder.decode(part, { stream: true });
    let nl;
    while ((nl = buf.indexOf("\n")) >= 0) {
      const line = buf.slice(0, nl).replace(/\r$/, "");
      buf = buf.slice(nl + 1);
      if (line === "") {
        if (data.length) {
          const raw = data.join("\n");
          let parsed = raw;
          try { parsed = JSON.parse(raw); } catch { /* plain text */ }
          yield { event: event ?? "message", data: parsed };
        }
        event = undefined;
        data = [];
      } else if (line.startsWith("event:")) event = line.slice(6).trim();
      else if (line.startsWith("data:")) data.push(line.slice(5).replace(/^ /, ""));
    }
  }
}

import { ProviderError } from "../lib/errors";

export const PROVIDER_TIMEOUT_MS = 90_000;

export function withTimeout(signal: AbortSignal | undefined, ms = PROVIDER_TIMEOUT_MS): AbortSignal {
  const timeout = AbortSignal.timeout(ms);
  return signal ? AbortSignal.any([signal, timeout]) : timeout;
}

/** fetch wrapper that never echoes request headers (which contain API keys) into errors. */
export async function providerFetch(url: string, init: RequestInit, label: string): Promise<Response> {
  let res: Response;
  try {
    res = await fetch(url, init);
  } catch (err) {
    if (err instanceof Error && (err.name === "AbortError" || err.name === "TimeoutError")) throw err;
    throw new ProviderError(502, `Couldn't reach ${label}.`);
  }
  if (!res.ok) {
    let detail = "";
    try {
      const j = (await res.json()) as { error?: { message?: string } | string; message?: string };
      detail = typeof j.error === "string" ? j.error : j.error?.message ?? j.message ?? "";
    } catch { /* body not JSON */ }
    throw new ProviderError(res.status, detail.slice(0, 300));
  }
  return res;
}

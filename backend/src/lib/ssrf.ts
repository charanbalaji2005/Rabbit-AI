/**
 * Validates a user-supplied provider base URL before the Worker calls it.
 * Blocks non-HTTPS, credentials in URLs, localhost and private/link-local/metadata addresses.
 * Note: hostname-based checks cannot stop DNS rebinding; Workers' outbound fetch
 * cannot reach your private network anyway, which limits the impact.
 */
export class UnsafeUrlError extends Error {}

function ipv4Private(host: string): boolean {
  const m = host.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
  if (!m) return false;
  const [a, b] = [Number(m[1]), Number(m[2])];
  return (
    a === 0 || a === 10 || a === 127 ||
    (a === 100 && b >= 64 && b <= 127) ||
    (a === 169 && b === 254) ||
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && b === 168) ||
    (a === 198 && (b === 18 || b === 19)) ||
    a >= 224
  );
}

function ipv6Private(host: string): boolean {
  const h = host.replace(/^\[|\]$/g, "").toLowerCase();
  if (!h.includes(":")) return false;
  return h === "::" || h === "::1" || h.startsWith("fc") || h.startsWith("fd") ||
    h.startsWith("fe80") || h.startsWith("::ffff:");
}

export function validateProviderUrl(input: string): string {
  let url: URL;
  try {
    url = new URL(input.trim());
  } catch {
    throw new UnsafeUrlError("Endpoint is not a valid URL");
  }
  if (url.protocol !== "https:") throw new UnsafeUrlError("Endpoint must use https://");
  if (url.username || url.password) throw new UnsafeUrlError("Endpoint must not contain credentials");
  const host = url.hostname.toLowerCase();
  if (
    host === "localhost" || host.endsWith(".localhost") || host.endsWith(".local") ||
    host.endsWith(".internal") || host === "metadata.google.internal" ||
    ipv4Private(host) || ipv6Private(host)
  ) {
    throw new UnsafeUrlError("Endpoint points to a private or local address");
  }
  url.hash = "";
  url.search = "";
  return url.toString().replace(/\/+$/, "");
}

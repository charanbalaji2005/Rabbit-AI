import { HttpError, ProviderError, providerErrorMessage } from "../lib/errors";
import { sseLine } from "../lib/sse";

export function safeErrorMessage(err: unknown, providerLabel: string): string {
  if (err instanceof ProviderError) return providerErrorMessage(err.status, providerLabel);
  if (err instanceof HttpError) return err.message;
  if (err instanceof Error && err.name === "TimeoutError") return `${providerLabel} took too long to respond.`;
  return "Something went wrong while generating a response.";
}

/** An SSE channel that tolerates the client going away mid-stream. */
export function sseChannel(requestSignal: AbortSignal) {
  const { readable, writable } = new TransformStream<Uint8Array>();
  const writer = writable.getWriter();
  const encoder = new TextEncoder();
  const abort = new AbortController();
  let closed = false;
  requestSignal.addEventListener("abort", () => {
    closed = true;
    abort.abort();
  });
  return {
    abort,
    get clientGone() {
      return closed;
    },
    async sendRaw(text: string) {
      if (closed) return;
      try {
        await writer.write(encoder.encode(text));
      } catch {
        closed = true;
        abort.abort();
      }
    },
    async send(event: string, data: unknown) {
      await this.sendRaw(sseLine(event, data));
    },
    async close() {
      try {
        await writer.close();
      } catch { /* already closed */ }
    },
    response(): Response {
      return new Response(readable, {
        headers: { "Content-Type": "text/event-stream; charset=utf-8", "Cache-Control": "no-cache, no-transform", "X-Accel-Buffering": "no" },
      });
    },
  };
}

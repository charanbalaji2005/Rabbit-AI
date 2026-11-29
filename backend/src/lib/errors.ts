export class HttpError extends Error {
  constructor(public status: 400 | 401 | 403 | 404 | 409 | 413 | 415 | 422 | 424 | 429 | 502 | 503, message: string) {
    super(message);
  }
}

/** Provider failures are mapped to messages that are safe to show the user. */
export class ProviderError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

export function providerErrorMessage(status: number, provider: string): string {
  if (status === 401 || status === 403) return `Your ${provider} API key was rejected. Check it in Provider keys.`;
  if (status === 402) return `Your ${provider} account has insufficient balance.`;
  if (status === 404) return `This model isn't available on ${provider}. Pick another model.`;
  if (status === 429) return `${provider} is rate limiting your key. Try again in a moment.`;
  if (status >= 500) return `${provider} is having trouble right now. Try again shortly.`;
  return `${provider} rejected the request (HTTP ${status}).`;
}

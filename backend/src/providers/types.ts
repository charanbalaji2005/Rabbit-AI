export type Role = "system" | "user" | "assistant";

export interface ImagePart {
  mime: string;
  /** base64, no data: prefix */
  data: string;
}

export interface ChatMessage {
  role: Role;
  content: string;
  /** Images for vision-capable models (user messages only). */
  images?: ImagePart[];
}

export interface ChatRequest {
  model: string;
  messages: ChatMessage[];
  temperature?: number;
  maxTokens?: number;
  signal?: AbortSignal;
}

export interface Credentials {
  apiKey: string;
  baseUrl?: string;
}

export interface ProviderAdapter {
  readonly id: string;
  readonly label: string;
  /** Yields text deltas as the provider streams them. */
  stream(req: ChatRequest, creds: Credentials): AsyncGenerator<string>;
  /** Cheap authenticated call used by "Test key". */
  test(creds: Credentials): Promise<void>;
  /** Live model IDs from the provider, when it exposes a listing. */
  listModels(creds: Credentials): Promise<string[]>;
}

export async function collect(gen: AsyncGenerator<string>): Promise<string> {
  let out = "";
  for await (const d of gen) out += d;
  return out;
}

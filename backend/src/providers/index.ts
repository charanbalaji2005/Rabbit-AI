import type { Env } from "../env";
import { AnthropicAdapter } from "./anthropic";
import { GeminiAdapter } from "./gemini";
import { OpenAICompatibleAdapter } from "./openai-compatible";
import type { ProviderAdapter } from "./types";
import { OPEN_MODELS, WorkersAIAdapter } from "./workers-ai";
import { PooledAdapter } from "../services/key-pool";

export const BYOK_PROVIDERS = ["openai", "anthropic", "gemini", "deepseek", "openrouter", "groq", "together", "custom"] as const;
export type ByokProvider = (typeof BYOK_PROVIDERS)[number];
export const FREE_PROVIDERS = ["free", "free-gemini", "free-openai"] as const;
export const ALL_PROVIDERS = [...BYOK_PROVIDERS, "nexora", ...FREE_PROVIDERS] as const;
/** Free-tier providers run on the server's own keys and count against the daily allowance. */
export const isFreeProvider = (p: string) => (FREE_PROVIDERS as readonly string[]).includes(p);

export function isProvider(p: string): p is (typeof ALL_PROVIDERS)[number] {
  return (ALL_PROVIDERS as readonly string[]).includes(p);
}

export function getAdapter(provider: string, env: Env): ProviderAdapter {
  switch (provider) {
    case "openai": return new OpenAICompatibleAdapter("openai", "OpenAI", "https://api.openai.com/v1");
    case "deepseek": return new OpenAICompatibleAdapter("deepseek", "DeepSeek", "https://api.deepseek.com/v1");
    case "openrouter": return new OpenAICompatibleAdapter("openrouter", "OpenRouter", "https://openrouter.ai/api/v1");
    case "groq": return new OpenAICompatibleAdapter("groq", "Groq", "https://api.groq.com/openai/v1");
    case "together": return new OpenAICompatibleAdapter("together", "Together AI", "https://api.together.xyz/v1");
    case "custom": return new OpenAICompatibleAdapter("custom", "Custom endpoint");
    case "anthropic": return new AnthropicAdapter();
    case "gemini": return new GeminiAdapter();
    case "nexora": return new WorkersAIAdapter(env.AI);
    // Server-key providers: every call goes through the key pool (priority order + automatic failover).
    case "free": return new PooledAdapter(new OpenAICompatibleAdapter("free", "Rabbit Free (Groq)", "https://api.groq.com/openai/v1"), "groq", env);
    case "free-gemini": return new PooledAdapter(new GeminiAdapter("free-gemini", "Rabbit Free (Gemini)"), "gemini", env);
    case "free-openai": return new PooledAdapter(new OpenAICompatibleAdapter("free-openai", "Rabbit (OpenAI)", "https://api.openai.com/v1"), "openai", env);
    default: throw new Error(`Unknown provider: ${provider}`);
  }
}

export interface CatalogModel {
  id: string;
  name: string;
  provider: string;
  description: string;
  context?: number;
  capabilities: string[];
}

/**
 * Suggested models per provider. Provider model IDs change often: users can also type any
 * model ID, and "Browse live models" fetches the real list from the provider with their key.
 */
export const MODEL_CATALOG: CatalogModel[] = [
  { id: "gpt-4.1-mini", name: "GPT-4.1 mini", provider: "openai", description: "Fast, low-cost general model", context: 1_000_000, capabilities: ["chat", "code", "finetune"] },
  { id: "gpt-4o-mini", name: "GPT-4o mini", provider: "openai", description: "Affordable and fine-tunable", context: 128_000, capabilities: ["chat", "finetune"] },
  { id: "gpt-4.1", name: "GPT-4.1", provider: "openai", description: "Strong coding and instruction following", context: 1_000_000, capabilities: ["chat", "code", "finetune"] },
  { id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", provider: "anthropic", description: "Balanced reasoning and writing", capabilities: ["chat", "code", "reasoning"] },
  { id: "claude-haiku-5-5", name: "Claude Haiku 5.5", provider: "anthropic", description: "Fastest Claude", capabilities: ["chat", "code"] },
  { id: "claude-opus-5-5", name: "Claude Opus 5.5", provider: "anthropic", description: "Most capable for complex work", capabilities: ["chat", "code", "reasoning"] },
  { id: "gemini-2.5-flash", name: "Gemini 2.5 Flash", provider: "gemini", description: "Fast multimodal model", context: 1_000_000, capabilities: ["chat", "code"] },
  { id: "gemini-2.5-pro", name: "Gemini 2.5 Pro", provider: "gemini", description: "Deep reasoning, long context", context: 1_000_000, capabilities: ["chat", "code", "reasoning"] },
  { id: "deepseek-chat", name: "DeepSeek Chat", provider: "deepseek", description: "General chat and coding", context: 64_000, capabilities: ["chat", "code"] },
  { id: "deepseek-reasoner", name: "DeepSeek Reasoner", provider: "deepseek", description: "Step-by-step reasoning", context: 64_000, capabilities: ["chat", "reasoning"] },
  { id: "openrouter/auto", name: "OpenRouter Auto", provider: "openrouter", description: "OpenRouter picks a model per request", capabilities: ["chat"] },
  { id: "meta-llama/Llama-3.3-70B-Instruct-Turbo", name: "Llama 3.3 70B Turbo", provider: "together", description: "Open model; fine-tunable with LoRA", capabilities: ["chat", "code", "finetune"] },
  { id: "openai/gpt-oss-120b", name: "GPT-OSS 120B", provider: "groq", description: "Open model on fast Groq hardware", context: 131_072, capabilities: ["chat", "code", "reasoning"] },
  ...OPEN_MODELS.map((m) => ({ id: m.id, name: m.name, provider: "nexora", description: "Open model hosted on Cloudflare Workers AI", capabilities: ["chat"] })),
];

import { zValidator } from "@hono/zod-validator";
import { and, desc, eq, inArray } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { agentExamples, agents, finetuneJobs } from "../db/schema";
import type { AppEnv } from "../env";
import { HttpError, ProviderError, providerErrorMessage } from "../lib/errors";
import { ownedAgent } from "../lib/ownership";
import { resolveCredentials } from "../services/credentials";

export const finetune = new Hono<AppEnv>();

const MIN_EXAMPLES = 10;
const OPENAI = "https://api.openai.com/v1";
const TERMINAL = ["succeeded", "failed", "cancelled"];

async function datasetJsonl(c: { get: (k: "db") => AppEnv["Variables"]["db"] }, agent: typeof agents.$inferSelect) {
  const rows = await c.get("db").select().from(agentExamples)
    .where(and(eq(agentExamples.agentId, agent.id), eq(agentExamples.approved, true))).orderBy(desc(agentExamples.createdAt)).limit(5000);
  const system = agent.systemPrompt.trim() || `You are ${agent.name}, a helpful AI agent.`;
  const lines = rows.map((r) => JSON.stringify({ messages: [
    { role: "system", content: system }, { role: "user", content: r.input }, { role: "assistant", content: r.output },
  ] }));
  return { jsonl: lines.join("\n"), count: rows.length };
}

async function openai(path: string, apiKey: string, init: RequestInit = {}) {
  const res = await fetch(`${OPENAI}${path}`, { ...init, headers: { Authorization: `Bearer ${apiKey}`, ...(init.headers ?? {}) } });
  if (!res.ok) {
    const j = (await res.json().catch(() => ({}))) as { error?: { message?: string } };
    throw new ProviderError(res.status, j.error?.message?.slice(0, 300) ?? "");
  }
  return res.json() as Promise<Record<string, unknown>>;
}

finetune.get("/:id/finetune", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const { count } = await datasetJsonl(c, agent);
  const jobs = await db.select().from(finetuneJobs).where(eq(finetuneJobs.agentId, agent.id)).orderBy(desc(finetuneJobs.createdAt));
  return c.json({ exampleCount: count, minExamples: MIN_EXAMPLES, jobs });
});

finetune.get("/:id/finetune/dataset", async (c) => {
  const agent = await ownedAgent(c.get("db"), c.get("user").id, c.req.param("id"));
  const { jsonl } = await datasetJsonl(c, agent);
  return c.body(jsonl, 200, { "Content-Type": "application/x-ndjson", "Content-Disposition": `attachment; filename="nexora-${agent.id}.jsonl"` });
});

/** Starts an OpenAI fine-tuning job with the user's own OpenAI key and the agent's approved examples. */
const TOGETHER = "https://api.together.xyz/v1";
async function together(path: string, apiKey: string, init: RequestInit = {}) {
  const res = await fetch(`${TOGETHER}${path}`, { ...init, headers: { Authorization: `Bearer ${apiKey}`, ...(init.headers ?? {}) } });
  if (!res.ok) {
    const j = (await res.json().catch(() => ({}))) as { error?: { message?: string }; message?: string };
    throw new ProviderError(res.status, (j.error?.message ?? j.message ?? "").slice(0, 300));
  }
  return res.json() as Promise<Record<string, unknown>>;
}
const TOGETHER_STATUS: Record<string, string> = { completed: "succeeded", error: "failed", cancelled: "cancelled", user_error: "failed" };

finetune.post("/:id/finetune", zValidator("json", z.object({ baseModel: z.string().max(140).default("gpt-4o-mini-2024-07-18"), provider: z.enum(["openai", "together"]).default("openai") })), async (c) => {
  const db = c.get("db");
  const user = c.get("user");
  const agent = await ownedAgent(db, user.id, c.req.param("id"));
  const { jsonl, count } = await datasetJsonl(c, agent);
  if (count < MIN_EXAMPLES) throw new HttpError(422, `Fine-tuning needs at least ${MIN_EXAMPLES} approved examples. This agent has ${count}.`);
  const { baseModel, provider } = c.req.valid("json");
  const { apiKey } = await resolveCredentials(db, c.env, user.id, provider);
  if (provider === "together") {
    try {
      const form = new FormData();
      form.append("purpose", "fine-tune");
      form.append("file", new Blob([jsonl], { type: "application/jsonl" }), `rabbit-ai-${agent.id}.jsonl`);
      const file = await together("/files/upload", apiKey, { method: "POST", body: form });
      const job = await together("/fine-tunes", apiKey, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ training_file: file.id, model: baseModel, n_epochs: 3, lora: true, suffix: "rabbit" }),
      });
      const [row] = await db.insert(finetuneJobs).values({
        agentId: agent.id, userId: user.id, provider: "together", externalJobId: String(job.id), baseModel, status: String(job.status ?? "queued"), exampleCount: count,
      }).returning();
      return c.json({ job: row }, 201);
    } catch (err) {
      if (err instanceof ProviderError) throw new HttpError(502, `${providerErrorMessage(err.status, "Together AI")} ${err.message}`.trim());
      throw err;
    }
  }
  try {
    const form = new FormData();
    form.append("purpose", "fine-tune");
    form.append("file", new Blob([jsonl], { type: "application/jsonl" }), `rabbit-ai-${agent.id}.jsonl`);
    const file = await openai("/files", apiKey, { method: "POST", body: form });
    const job = await openai("/fine_tuning/jobs", apiKey, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ training_file: file.id, model: baseModel, suffix: "rabbit" }),
    });
    const [row] = await db.insert(finetuneJobs).values({
      agentId: agent.id, userId: user.id, provider: "openai", externalJobId: String(job.id), baseModel,
      status: String(job.status ?? "queued"), exampleCount: count,
    }).returning();
    return c.json({ job: row }, 201);
  } catch (err) {
    if (err instanceof ProviderError) throw new HttpError(502, `${providerErrorMessage(err.status, "OpenAI")} ${err.message}`.trim());
    throw err;
  }
});

finetune.post("/:id/finetune/refresh", async (c) => {
  const db = c.get("db");
  const user = c.get("user");
  const agent = await ownedAgent(db, user.id, c.req.param("id"));
  const pending = await db.select().from(finetuneJobs)
    .where(and(eq(finetuneJobs.agentId, agent.id)));
  const open = pending.filter((j) => !TERMINAL.includes(j.status));
  if (open.length) {
    for (const j of open.filter((x) => x.provider === "together")) {
      const { apiKey } = await resolveCredentials(db, c.env, user.id, "together");
      const job = await together(`/fine-tunes/${encodeURIComponent(j.externalJobId)}`, apiKey).catch(() => null);
      if (!job) continue;
      await db.update(finetuneJobs).set({
        status: TOGETHER_STATUS[String(job.status)] ?? String(job.status), fineTunedModel: (job.output_name as string | null) ?? null, updatedAt: new Date(),
      }).where(eq(finetuneJobs.id, j.id));
    }
  }
  const openAi = open.filter((x) => x.provider === "openai");
  if (openAi.length) {
    const { apiKey } = await resolveCredentials(db, c.env, user.id, "openai");
    for (const j of openAi) {
      const job = await openai(`/fine_tuning/jobs/${encodeURIComponent(j.externalJobId)}`, apiKey).catch(() => null);
      if (!job) continue;
      const err = job.error as { message?: string } | null;
      await db.update(finetuneJobs).set({
        status: String(job.status), fineTunedModel: (job.fine_tuned_model as string | null) ?? null,
        error: err?.message ?? null, updatedAt: new Date(),
      }).where(eq(finetuneJobs.id, j.id));
    }
  }
  const jobs = await db.select().from(finetuneJobs).where(eq(finetuneJobs.agentId, agent.id)).orderBy(desc(finetuneJobs.createdAt));
  return c.json({ jobs });
});

finetune.post("/:id/finetune/:jobId/apply", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const [job] = await db.select().from(finetuneJobs)
    .where(and(eq(finetuneJobs.id, c.req.param("jobId")), eq(finetuneJobs.agentId, agent.id), inArray(finetuneJobs.status, ["succeeded"]))).limit(1);
  if (!job?.fineTunedModel) throw new HttpError(409, "This job hasn't produced a model yet.");
  const [row] = await db.update(agents).set({ provider: job.provider, model: job.fineTunedModel, updatedAt: new Date() }).where(eq(agents.id, agent.id)).returning();
  return c.json({ agent: row });
});

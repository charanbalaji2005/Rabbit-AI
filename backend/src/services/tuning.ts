import { and, desc, eq } from "drizzle-orm";
import type { DB } from "../db/client";
import { agentExamples, agentMemories, tuningRuns } from "../db/schema";
import type { Env } from "../env";
import { HttpError } from "../lib/errors";
import { getAdapter, isFreeProvider } from "../providers";
import { collect, type ChatMessage } from "../providers/types";
import { resolveCredentials } from "./credentials";
import { consumeFree } from "./free-tier";
import { logEvent, type Agent } from "./learning";
import { formatKnowledge, retrieve } from "./rag";

async function call(db: DB, env: Env, agent: Agent, messages: ChatMessage[], maxTokens: number, temperature = 0.2) {
  const creds = await resolveCredentials(db, env, agent.userId, agent.provider);
  return collect(getAdapter(agent.provider, env).stream({ model: agent.model, messages, maxTokens, temperature }, creds));
}

const json = <T>(raw: string, open = "{", close = "}"): T => JSON.parse(raw.slice(raw.indexOf(open), raw.lastIndexOf(close) + 1)) as T;

/** Drafts training examples for a goal, grounded in the agent's knowledge. Saved unapproved for review. */
export async function generateExamples(db: DB, env: Env, agent: Agent, goal: string, count: number) {
  if (isFreeProvider(agent.provider)) await consumeFree(db, env, agent.userId);
  const knowledge = await retrieve(db, env, agent.id, goal, 4, undefined, 2400);
  const raw = await call(db, env, agent, [
    { role: "system", content: `You write training data for an AI agent. Produce ${count} diverse, realistic user requests for the goal and the ideal answer for each, in the agent's voice. Ground answers in the reference knowledge when relevant; never invent facts beyond it. Vary difficulty and phrasing. JSON array only: [{"input":"…","output":"…"}]` },
    { role: "user", content: `Agent instructions:\n${agent.systemPrompt.slice(0, 1500) || "(none)"}\n\nGoal:\n${goal}\n\n${knowledge.length ? `Reference knowledge:\n${formatKnowledge(knowledge)}` : ""}` },
  ], 3000, 0.7);
  let items: { input?: string; output?: string }[] = [];
  try {
    items = json(raw, "[", "]");
  } catch {
    throw new HttpError(502, "The model didn't return usable examples. Try again or use a stronger model.");
  }
  const rows = items.filter((i) => typeof i.input === "string" && typeof i.output === "string" && i.input.length > 3 && i.output.length > 3)
    .slice(0, count).map((i) => ({ agentId: agent.id, userId: agent.userId, input: i.input!.slice(0, 8000), output: i.output!.slice(0, 16000), source: "synthetic", approved: false }));
  if (rows.length) await db.insert(agentExamples).values(rows);
  await logEvent(db, agent, "tuning", `Drafted ${rows.length} training examples for “${goal.slice(0, 80)}”`);
  return rows.length;
}

/** Imports JSONL ({"input","output"} or OpenAI {"messages":[…]}) or two-column CSV. */
export function parseDataset(text: string): { input: string; output: string }[] {
  const out: { input: string; output: string }[] = [];
  const t = text.trim();
  if (t.startsWith("{") || t.startsWith("[")) {
    const lines = t.startsWith("[") ? (JSON.parse(t) as unknown[]).map((x) => JSON.stringify(x)) : t.split(/\n+/);
    for (const line of lines) {
      try {
        const j = JSON.parse(line) as { input?: string; output?: string; prompt?: string; completion?: string; messages?: { role: string; content: string }[] };
        if (j.messages) {
          const u = [...j.messages].reverse().find((m) => m.role === "user");
          const a = [...j.messages].reverse().find((m) => m.role === "assistant");
          if (u && a) out.push({ input: u.content, output: a.content });
        } else if ((j.input ?? j.prompt) && (j.output ?? j.completion)) out.push({ input: (j.input ?? j.prompt)!, output: (j.output ?? j.completion)! });
      } catch { /* skip bad line */ }
    }
  } else {
    for (const line of t.split(/\r?\n/).slice(/^input\s*,\s*output/i.test(t) ? 1 : 0)) {
      const m = line.match(/^\s*"((?:[^"]|"")*)"\s*,\s*"((?:[^"]|"")*)"\s*$/) ?? line.match(/^([^,]+),(.+)$/);
      if (m) out.push({ input: m[1]!.replace(/""/g, '"').trim(), output: m[2]!.replace(/""/g, '"').trim() });
    }
  }
  return out.filter((r) => r.input && r.output).slice(0, 2000);
}

const META = `You are a prompt engineer. Rewrite the agent's system prompt so it reliably produces answers like the reference examples and satisfies the goal.
Keep everything still true from the current prompt, fold in the lessons, state concrete rules for format, tone, length and domain, and include 1-2 compact exemplars only if they add a lot.
Under 2,200 characters. Output the new system prompt only, no commentary.`;

/**
 * Free "instant tune": optimizes the agent's system prompt on its approved examples and
 * proves it on held-out examples. Scores come from a pairwise judge (1–10) against the
 * reference answers. Nothing changes until the user applies the run.
 */
export async function instantTune(db: DB, env: Env, agent: Agent, goal: string, kind: "prompt" | "auto" = "prompt") {
  const examples = await db.select().from(agentExamples)
    .where(and(eq(agentExamples.agentId, agent.id), eq(agentExamples.approved, true))).orderBy(desc(agentExamples.createdAt)).limit(40);
  if (examples.length < 4) throw new HttpError(422, `Instant tune needs at least 4 approved examples (this agent has ${examples.length}). Approve drafted examples or add your own.`);
  if (isFreeProvider(agent.provider)) {
    for (let i = 0; i < 3; i++) await consumeFree(db, env, agent.userId);
  }
  const holdoutN = Math.min(4, Math.max(2, Math.floor(examples.length / 4)));
  const holdout = examples.slice(0, holdoutN);
  const train = examples.slice(holdoutN, holdoutN + 12);
  const lessons = await db.select({ content: agentMemories.content }).from(agentMemories)
    .where(and(eq(agentMemories.agentId, agent.id), eq(agentMemories.status, "active"), eq(agentMemories.enabled, true))).limit(20);
  const before = agent.systemPrompt.trim() || `You are ${agent.name}, a helpful AI agent.`;
  const after = (await call(db, env, agent, [
    { role: "system", content: META },
    { role: "user", content: `Goal: ${goal || "Answer like the examples."}\n\nCurrent prompt:\n${before.slice(0, 3000)}\n\nLessons learned:\n${lessons.map((l) => `- ${l.content}`).join("\n") || "(none)"}\n\nReference examples:\n${train.map((e) => `USER: ${e.input.slice(0, 500)}\nIDEAL: ${e.output.slice(0, 900)}`).join("\n---\n")}` },
  ], 900)).trim().replace(/^```\w*\n?|```$/g, "").slice(0, 3000);
  if (after.length < 40) throw new HttpError(502, "The model couldn't draft a better prompt. Try a stronger model.");

  const answer = (system: string, input: string) => call(db, env, agent, [{ role: "system", content: system }, { role: "user", content: input.slice(0, 2000) }], 450, 0);
  const pairs = await Promise.all(holdout.map(async (e) => ({ e, a: await answer(before, e.input), b: await answer(after, e.input) })));
  const judged = await call(db, env, agent, [
    { role: "system", content: 'You grade answers against a reference answer for correctness, completeness and matching its style. Score each answer 1-10. JSON only: {"scores":[{"a":0,"b":0}]} in the same order as the cases.' },
    { role: "user", content: pairs.map((p, i) => `CASE ${i + 1}\nUSER: ${p.e.input.slice(0, 400)}\nREFERENCE: ${p.e.output.slice(0, 600)}\nANSWER A: ${p.a.slice(0, 700)}\nANSWER B: ${p.b.slice(0, 700)}`).join("\n\n") },
  ], 200, 0);
  let scores: { a: number; b: number }[] = [];
  try {
    scores = json<{ scores: { a: number; b: number }[] }>(judged).scores.slice(0, pairs.length);
  } catch {
    throw new HttpError(502, "Evaluation failed to return scores. Try again.");
  }
  const avg = (k: "a" | "b") => Math.round((scores.reduce((n, s) => n + Number(s[k] || 0), 0) / Math.max(1, scores.length)) * 10) / 10;
  const [run] = await db.insert(tuningRuns).values({
    agentId: agent.id, userId: agent.userId, kind, goal, status: "completed",
    baselineScore: avg("a"), tunedScore: avg("b"), promptBefore: before, promptAfter: after,
    details: { trainExamples: train.length, heldOut: holdout.length, cases: pairs.map((p, i) => ({ input: p.e.input.slice(0, 200), before: scores[i]?.a ?? null, after: scores[i]?.b ?? null })) },
  }).returning();
  await logEvent(db, agent, "tuning", `Instant tune: ${avg("a")} → ${avg("b")} on ${holdout.length} held-out examples`);
  return run!;
}

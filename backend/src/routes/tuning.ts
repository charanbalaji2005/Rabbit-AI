import { zValidator } from "@hono/zod-validator";
import { and, desc, eq } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { agentExamples, agents, tuningRuns } from "../db/schema";
import type { AppEnv } from "../env";
import { HttpError } from "../lib/errors";
import { ownedAgent } from "../lib/ownership";
import { logEvent } from "../services/learning";
import { generateExamples, instantTune, parseDataset } from "../services/tuning";

export const tuning = new Hono<AppEnv>();

tuning.get("/:id/tune/runs", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  return c.json({ runs: await db.select().from(tuningRuns).where(eq(tuningRuns.agentId, agent.id)).orderBy(desc(tuningRuns.createdAt)).limit(30) });
});

tuning.post("/:id/tune/generate", zValidator("json", z.object({ goal: z.string().trim().min(5).max(1000), count: z.number().int().min(3).max(12).default(8) })), async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const { goal, count } = c.req.valid("json");
  return c.json({ created: await generateExamples(db, c.env, agent, goal, count) }, 201);
});

tuning.post("/:id/tune/import", zValidator("json", z.object({ data: z.string().min(5).max(900_000), approve: z.boolean().default(true) })), async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const { data, approve } = c.req.valid("json");
  const rows = parseDataset(data);
  if (!rows.length) throw new HttpError(422, "No examples found. Use JSONL with input/output (or OpenAI messages), or CSV with two columns.");
  for (let i = 0; i < rows.length; i += 200) {
    await db.insert(agentExamples).values(rows.slice(i, i + 200).map((r) => ({ agentId: agent.id, userId: agent.userId, input: r.input.slice(0, 8000), output: r.output.slice(0, 16000), source: "import", approved: approve })));
  }
  await logEvent(db, agent, "example", `Imported ${rows.length} training examples`);
  return c.json({ imported: rows.length }, 201);
});

tuning.post("/:id/tune/prompt", zValidator("json", z.object({ goal: z.string().trim().max(1000).default("") })), async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  return c.json({ run: await instantTune(db, c.env, agent, c.req.valid("json").goal) }, 201);
});

tuning.post("/:id/tune/runs/:runId/:action{apply|revert}", async (c) => {
  const db = c.get("db");
  const agent = await ownedAgent(db, c.get("user").id, c.req.param("id"));
  const [run] = await db.select().from(tuningRuns).where(and(eq(tuningRuns.id, c.req.param("runId")), eq(tuningRuns.agentId, agent.id))).limit(1);
  if (!run?.promptAfter || !run.promptBefore) throw new HttpError(404, "Tuning run not found");
  const apply = c.req.param("action") === "apply";
  await db.update(agents).set({ systemPrompt: apply ? run.promptAfter : run.promptBefore, updatedAt: new Date() }).where(eq(agents.id, agent.id));
  await db.update(tuningRuns).set({ applied: apply }).where(eq(tuningRuns.id, run.id));
  await logEvent(db, agent, "tuning", apply ? `Applied tuned instructions (${run.baselineScore} → ${run.tunedScore})` : "Reverted to previous instructions");
  return c.json({ applied: apply });
});

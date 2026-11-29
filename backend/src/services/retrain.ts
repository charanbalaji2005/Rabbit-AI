import { inArray, sql, eq } from "drizzle-orm";
import { getDb } from "../db/client";
import { agents, tuningRuns } from "../db/schema";
import type { Env } from "../env";
import { logEvent } from "./learning";
import { instantTune } from "./tuning";

export const RETRAIN_AFTER = 5;

/**
 * The retraining decision: keep the new instructions only if they are clearly better on
 * held-out examples (+0.5 on average, at least 6/10) and no single case got much worse.
 */
export function shouldApply(baseline: number, tuned: number, cases: { before: number | null; after: number | null }[]): boolean {
  if (tuned - baseline < 0.5 || tuned < 6) return false;
  return !cases.some((c) => c.before !== null && c.after !== null && c.after < c.before - 2);
}

/** Cron job: retrain agents with enough new approved examples since their last tuning run. */
export async function runAutoRetrain(env: Env, limit = 2) {
  const db = getDb(env.DATABASE_URL);
  const due = (await db.execute<{ id: string }>(sql`
    select a.id from agents a
    where a.auto_retrain and a.learning_enabled
      and (select count(*) from agent_examples e where e.agent_id = a.id and e.approved
           and e.created_at > coalesce((select max(t.created_at) from tuning_runs t where t.agent_id = a.id), 'epoch'::timestamptz)) >= ${RETRAIN_AFTER}
    order by a.updated_at desc limit ${limit}`)).rows.map((r) => r.id);
  if (!due.length) return [];
  const list = await db.select().from(agents).where(inArray(agents.id, due));
  const results: { agentId: string; applied: boolean; error?: string }[] = [];
  for (const agent of list) {
    try {
      const run = await instantTune(db, env, agent, "Auto-retrain on new feedback", "auto");
      const cases = ((run.details.cases as { before: number | null; after: number | null }[]) ?? []);
      const apply = shouldApply(run.baselineScore ?? 0, run.tunedScore ?? 0, cases);
      if (apply) {
        await db.update(agents).set({ systemPrompt: run.promptAfter!, updatedAt: new Date() }).where(eq(agents.id, agent.id));
        await db.update(tuningRuns).set({ applied: true }).where(eq(tuningRuns.id, run.id));
      }
      await logEvent(db, agent, "tuning", apply
        ? `Retrained itself: ${run.baselineScore} → ${run.tunedScore} on held-out examples (applied)`
        : `Retrain checked: ${run.baselineScore} → ${run.tunedScore}, not better enough, kept current instructions`);
      results.push({ agentId: agent.id, applied: apply });
    } catch (e) {
      results.push({ agentId: agent.id, applied: false, error: e instanceof Error ? e.message.slice(0, 120) : "failed" });
      // Record an attempt so a failing agent isn't retried every hour.
      await db.insert(tuningRuns).values({ agentId: agent.id, userId: agent.userId, kind: "auto", goal: "Auto-retrain", status: "failed", details: { error: results.at(-1)!.error } });
    }
  }
  // Housekeeping: incognito / abandoned uploads that never got attached to a message.
  await db.execute(sql`delete from attachments where message_id is null and created_at < now() - interval '24 hours'`);
  return results;
}

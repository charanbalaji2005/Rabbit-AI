import { zValidator } from "@hono/zod-validator";
import { and, desc, eq, lt } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { agentExamples, agents, conversations, messages } from "../db/schema";
import type { AppEnv } from "../env";
import { HttpError } from "../lib/errors";
import { logEvent, reflectOnFeedback } from "../services/learning";

export const feedback = new Hono<AppEnv>();

const body = z.object({ value: z.union([z.literal(-1), z.literal(0), z.literal(1)]), note: z.string().trim().max(1000).optional() });

/**
 * The core teaching loop:
 *  👍 saves the exchange as an approved example (few-shot + fine-tune data).
 *  👎 with a note asks the agent's model to distill a lesson, stored as a memory.
 */
feedback.post("/:id/feedback", zValidator("json", body), async (c) => {
  const db = c.get("db");
  const user = c.get("user");
  const { value, note } = c.req.valid("json");
  const [msg] = await db.select().from(messages)
    .where(and(eq(messages.id, c.req.param("id")), eq(messages.userId, user.id), eq(messages.role, "assistant"))).limit(1);
  if (!msg) throw new HttpError(404, "Message not found");

  await db.update(messages).set({ feedback: value, feedbackNote: note ?? null }).where(eq(messages.id, msg.id));

  const [conv] = await db.select().from(conversations).where(eq(conversations.id, msg.conversationId)).limit(1);
  const [agent] = conv?.agentId ? await db.select().from(agents).where(eq(agents.id, conv.agentId)).limit(1) : [];
  if (!agent) return c.json({ saved: true, learned: null });

  const [question] = await db.select().from(messages)
    .where(and(eq(messages.conversationId, msg.conversationId), eq(messages.role, "user"), lt(messages.createdAt, msg.createdAt)))
    .orderBy(desc(messages.createdAt)).limit(1);

  let learned: "example" | "lesson" | null = null;
  if (value === 1 && question && msg.content.trim()) {
    await db.insert(agentExamples).values({
      agentId: agent.id, userId: user.id, input: question.content, output: msg.content, source: "feedback", sourceMessageId: msg.id,
    }).onConflictDoNothing();
    await logEvent(db, agent, "example", `Saved an approved example: “${question.content.slice(0, 80)}”`);
    learned = "example";
  } else {
    await db.delete(agentExamples).where(eq(agentExamples.sourceMessageId, msg.id));
  }
  if (value === -1 && note && agent.learningEnabled && question) {
    c.executionCtx.waitUntil(
      reflectOnFeedback(db, c.env, agent, question.content, msg.content, note).catch(() => console.error("reflection failed")),
    );
    learned = "lesson";
  }
  return c.json({ saved: true, learned });
});

import { and, eq } from "drizzle-orm";
import type { DB } from "../db/client";
import { agents } from "../db/schema";
import { HttpError } from "./errors";

/** Loads an agent only if it belongs to the session user. Never trust client-supplied user IDs. */
export async function ownedAgent(db: DB, userId: string, agentId: string) {
  if (!/^[0-9a-f-]{36}$/i.test(agentId)) throw new HttpError(404, "Agent not found");
  const [agent] = await db.select().from(agents).where(and(eq(agents.id, agentId), eq(agents.userId, userId))).limit(1);
  if (!agent) throw new HttpError(404, "Agent not found");
  return agent;
}

export const isUuid = (s: string) => /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s);

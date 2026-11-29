import { zValidator } from "@hono/zod-validator";
import { and, desc, eq } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { agentExamples, resumeGrades } from "../db/schema";
import type { AppEnv } from "../env";
import { HttpError } from "../lib/errors";
import { ownedAgent } from "../lib/ownership";
import { extractText } from "../services/extract";
import { logEvent, saveLearned } from "../services/learning";
import { correctionExample, gradeResume } from "../services/resume";

export const resume = new Hono<AppEnv>();

const field = (v: unknown) => (typeof v === "string" && v.trim() ? v.trim() : null);

resume.post("/grade", async (c) => {
  const db = c.get("db");
  const user = c.get("user");
  const form = await c.req.parseBody();
  const file = form["file"];
  if (!(file instanceof File)) throw new HttpError(400, "Attach the resume (PDF or DOCX) in the “file” field.");
  const agentId = field(form["agentId"]);
  const agent = agentId ? await ownedAgent(db, user.id, agentId) : null;
  let text: string;
  try {
    text = await extractText(file.name, new Uint8Array(await file.arrayBuffer()));
  } catch (e) {
    if (e instanceof HttpError) throw e;
    throw new HttpError(422, "Couldn’t read that file. Upload a text-based PDF or DOCX (not a scanned image).");
  }
  const row = await gradeResume(db, c.env, {
    userId: user.id, agent, fileName: file.name, resumeText: text,
    jobDescription: field(form["jobDescription"])?.slice(0, 8000), githubUsername: field(form["githubUsername"]),
  });
  return c.json({ grade: row }, 201);
});

resume.get("/grades", async (c) => {
  const rows = await c.get("db").select({
    id: resumeGrades.id, fileName: resumeGrades.fileName, overall: resumeGrades.overall, correctedOverall: resumeGrades.correctedOverall,
    agentId: resumeGrades.agentId, model: resumeGrades.model, createdAt: resumeGrades.createdAt, githubUsername: resumeGrades.githubUsername,
  }).from(resumeGrades).where(eq(resumeGrades.userId, c.get("user").id)).orderBy(desc(resumeGrades.createdAt)).limit(100);
  return c.json({ grades: rows });
});

resume.get("/grades/:id", async (c) => {
  const [row] = await c.get("db").select().from(resumeGrades)
    .where(and(eq(resumeGrades.id, c.req.param("id")), eq(resumeGrades.userId, c.get("user").id))).limit(1);
  if (!row) throw new HttpError(404, "Grade not found");
  return c.json({ grade: row });
});

/**
 * Teach the grader: your corrected score becomes an approved example it calibrates against,
 * and your note becomes a grading lesson.
 */
resume.post("/grades/:id/correct", zValidator("json", z.object({ overall: z.number().int().min(0).max(100), note: z.string().trim().max(1000).optional() })), async (c) => {
  const db = c.get("db");
  const user = c.get("user");
  const { overall, note } = c.req.valid("json");
  const [row] = await db.select().from(resumeGrades).where(and(eq(resumeGrades.id, c.req.param("id")), eq(resumeGrades.userId, user.id))).limit(1);
  if (!row) throw new HttpError(404, "Grade not found");
  await db.update(resumeGrades).set({ correctedOverall: overall, correctionNote: note ?? null }).where(eq(resumeGrades.id, row.id));
  if (!row.agentId) return c.json({ saved: true, trained: false });
  const agent = await ownedAgent(db, user.id, row.agentId);
  const ex = correctionExample(row, overall, note);
  await db.insert(agentExamples).values({ agentId: agent.id, userId: user.id, input: ex.input, output: ex.output, source: "resume-correction" });
  await logEvent(db, agent, "example", `Calibrated grading: ${row.fileName} ${row.overall} → ${overall}`);
  if (note) {
    await saveLearned(db, c.env, agent, { content: `When grading resumes: ${note}`, category: "lesson", reason: `From your correction of ${row.fileName}`, confidence: 0.95, source: "feedback", explicit: true });
  }
  return c.json({ saved: true, trained: true });
});

resume.delete("/grades/:id", async (c) => {
  await c.get("db").delete(resumeGrades).where(and(eq(resumeGrades.id, c.req.param("id")), eq(resumeGrades.userId, c.get("user").id)));
  return c.json({ deleted: true });
});

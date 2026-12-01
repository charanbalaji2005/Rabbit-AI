import { zValidator } from "@hono/zod-validator";
import { and, asc, count, desc, eq, inArray } from "drizzle-orm";
import { Hono } from "hono";
import { z } from "zod";
import { attachments, conversations, messages, usageLogs } from "../db/schema";
import { generateImage } from "../services/image-gen";
import { toBase64 } from "../lib/crypto";
import type { AppEnv } from "../env";
import { HttpError } from "../lib/errors";
import { ownedAgent } from "../lib/ownership";
import { getAdapter, isFreeProvider, isProvider } from "../providers";
import type { ChatMessage } from "../providers/types";
import { resolveCredentials } from "../services/credentials";
import { consumeFree } from "../services/free-tier";
import { buildSystemPrompt, explicitInstruction, extractMemories, retrieveContext, saveLearned, type Agent, type LearnedContext } from "../services/learning";
import { webSearch } from "../services/websearch";
import { verifyUnlockToken } from "../services/chat-lock";
import { formatRepos, githubToken, searchRepos, type RepoResult } from "../services/github";
import { learnFromChat, memorySettings, recallUserMemories, rememberForUser } from "../services/user-memory";
import { FILES_GUIDE, FORMAT_GUIDE } from "../services/format";
import { describeImage, supportsVision } from "../services/vision";
import { compress } from "../services/compress";
import type { DB } from "../db/client";
import type { ImagePart } from "../providers/types";
import { decideTools } from "../services/tools";
import { randomToken } from "../lib/crypto";
import { safeErrorMessage, sseChannel } from "../services/stream";

const chatBody = z.object({
  conversationId: z.uuid().optional(),
  agentId: z.uuid().optional(),
  provider: z.string().max(40).optional(),
  model: z.string().max(200).optional(),
  message: z.string().trim().min(1).max(32_000),
  attachment: z.object({ name: z.string().max(200), text: z.string().max(200_000) }).optional(),
  /** Files uploaded via POST /v1/attachments. */
  attachmentIds: z.array(z.uuid()).max(10).optional(),
  /** Incognito: nothing is stored and the agent doesn't learn. The client sends the history. */
  incognito: z.boolean().optional(),
  history: z.array(z.object({ role: z.enum(["user", "assistant"]), content: z.string().max(32_000) })).max(30).optional(),
  /** true = search now, false = never, omitted = agent setting decides */
  webSearch: z.boolean().optional(),
});

const DEFAULT_SYSTEM = "You are Rabbit AI, a precise and friendly AI assistant. Use Markdown for structure and fenced code blocks for code.";

export const chat = new Hono<AppEnv>();

chat.post("/chat", zValidator("json", chatBody), async (c) => {
  const db = c.get("db");
  const user = c.get("user");
  const body = c.req.valid("json");
  const incognito = body.incognito === true;
  if (incognito && body.conversationId) throw new HttpError(400, "Incognito chats aren't saved, so they can't continue a saved conversation.");

  let conv: typeof conversations.$inferSelect | undefined;
  if (body.conversationId) {
    [conv] = await db.select().from(conversations)
      .where(and(eq(conversations.id, body.conversationId), eq(conversations.userId, user.id))).limit(1);
    if (!conv) throw new HttpError(404, "Conversation not found");
    if (conv.locked && !(await verifyUnlockToken(c.env.BETTER_AUTH_SECRET, user.id, c.req.header("x-chat-unlock")))) {
      throw new HttpError(403, "This chat is locked. Unlock it to continue.");
    }
  }
  const agentId = body.agentId ?? conv?.agentId ?? undefined;
  const agent: Agent | null = agentId ? await ownedAgent(db, user.id, agentId) : null;
  const provider = agent?.provider ?? body.provider ?? conv?.provider;
  const model = agent?.model ?? body.model ?? conv?.model;
  if (!provider || !model || !isProvider(provider)) throw new HttpError(400, "Choose an agent or a model first.");

  const creds = await resolveCredentials(db, c.env, user.id, provider);
  const adapter = getAdapter(provider, c.env);

  if (!conv && !incognito) {
    [conv] = await db.insert(conversations).values({
      userId: user.id, agentId: agent?.id, provider, model,
      title: body.message.replace(/\s+/g, " ").slice(0, 60),
    }).returning();
  }
  const conversation: Pick<typeof conversations.$inferSelect, "id" | "title" | "shareToken" | "locked"> =
    conv ?? { id: "", title: "Incognito chat", shareToken: null, locked: false };

  let history = incognito
    ? (body.history ?? []).slice(-20).map((m) => ({ id: "", role: m.role as string, content: m.content })).filter((m) => m.content.trim())
    : (await db.select({ id: messages.id, role: messages.role, content: messages.content }).from(messages)
      .where(and(eq(messages.conversationId, conversation.id), inArray(messages.status, ["complete", "stopped"])))
      .orderBy(desc(messages.createdAt)).limit(20)).reverse()
      .filter((m) => m.content.trim());

  // Backend tools chosen from the message itself: regenerate, share, unshare, web search.
  const searchMode = body.webSearch === undefined ? ((agent?.webSearch ?? "auto") as "off" | "auto" | "always") : body.webSearch ? "always" : "off";
  const lastAssistant = [...history].reverse().find((m) => m.role === "assistant");
  const decision = await decideTools(c.env, { message: body.message, lastAssistant: lastAssistant?.content, hasHistory: history.length > 0, searchMode });

  // Image generation (services/image-gen.ts: Gemini → Pollinations → optional OpenAI). The image is
  // stored like an uploaded attachment, so it stays private and loads in the app via the API.
  if (decision.tool === "image") {
    const prompt = decision.query ?? body.message;
    const label = prompt.replace(/[*_`\[\]]/g, "").slice(0, 120);
    const ch = sseChannel(c.req.raw.signal);
    c.executionCtx.waitUntil((async () => {
      await ch.send("meta", { conversationId: incognito ? null : conversation.id, messageId: null, provider: "nexora-tool", model: "image", title: conversation.title, incognito });
      let reply: string;
      let messageId: string | null = null;
      try {
        const img = await generateImage(c.env, prompt);
        const b64 = toBase64(img.bytes);
        if (incognito) {
          reply = `Here’s your image of **${label}**:\n\n![${label}](data:${img.mime};base64,${b64})`;
        } else {
          const [, a2] = await db.insert(messages).values([
            { conversationId: conversation.id, userId: user.id, role: "user", content: body.message },
            { conversationId: conversation.id, userId: user.id, role: "assistant", content: "", provider: "nexora-tool", model: "image", usage: { tool: { name: "image", provider: img.provider } } },
          ]).returning({ id: messages.id });
          messageId = a2!.id;
          const [att] = await db.insert(attachments).values({
            userId: user.id, conversationId: conversation.id, messageId, name: `${label.slice(0, 60) || "image"}.png`, mime: img.mime,
            size: img.bytes.byteLength, kind: "image", status: "ready", imageData: b64, meta: { generated: true, provider: img.provider, prompt },
          }).returning({ id: attachments.id });
          reply = `Here’s your image of **${label}**:\n\n![${label}](attachment:${att!.id})\n\nWant changes? Ask again with more detail.`;
          await db.update(messages).set({ content: reply }).where(eq(messages.id, messageId));
        }
      } catch {
        reply = "I couldn’t create that image right now: the image services are busy or not set up on this server. Try again in a minute.";
        if (!incognito) {
          await db.insert(messages).values([
            { conversationId: conversation.id, userId: user.id, role: "user", content: body.message },
            { conversationId: conversation.id, userId: user.id, role: "assistant", content: reply, provider: "nexora-tool", model: "image" },
          ]);
        }
      }
      if (messageId) await ch.send("meta", { conversationId: conversation.id, messageId, provider: "nexora-tool", model: "image", title: conversation.title });
      await ch.send("delta", { text: reply });
      await ch.send("done", { status: "complete" });
      await ch.close();
    })());
    return ch.response();
  }

  if ((decision.tool === "share" || decision.tool === "unshare") && (incognito || conversation.locked)) {
    const reply = incognito ? "Incognito chats aren’t saved, so there’s nothing to share. Start a normal chat to share it." : "This chat is locked. Unlock it from History before sharing.";
    const ch = sseChannel(c.req.raw.signal);
    c.executionCtx.waitUntil((async () => {
      await ch.send("meta", { conversationId: conv?.id ?? null, messageId: null, provider: "nexora-tool", model: decision.tool, title: conversation.title, incognito });
      await ch.send("delta", { text: reply });
      await ch.send("done", { status: "complete" });
      await ch.close();
    })());
    return ch.response();
  }
  if (decision.tool === "share" || decision.tool === "unshare") {
    const share = decision.tool === "share";
    const token = share ? conversation.shareToken ?? randomToken(16) : null;
    await db.update(conversations).set({ shareToken: token, sharedAt: share ? new Date() : null }).where(eq(conversations.id, conversation.id));
    const url = token ? `${c.env.BETTER_AUTH_URL.replace(/\/+$/, "")}/s/${token}` : null;
    const reply = share
      ? `Here’s a read-only link to this chat:\n\n${url}\n\nAnyone with the link can view it. Say “stop sharing” any time to turn it off.`
      : "Done. This chat is private again and the old link no longer works.";
    const [, a2] = await db.insert(messages).values([
      { conversationId: conversation.id, userId: user.id, role: "user", content: body.message },
      { conversationId: conversation.id, userId: user.id, role: "assistant", content: reply, provider: "nexora-tool", model: decision.tool, usage: { tool: { name: decision.tool, url } } },
    ]).returning({ id: messages.id });
    const ch = sseChannel(c.req.raw.signal);
    c.executionCtx.waitUntil((async () => {
      await ch.send("meta", { conversationId: conversation.id, messageId: a2!.id, provider: "nexora-tool", model: decision.tool, title: conversation.title });
      await ch.send("tool", { name: decision.tool, url });
      await ch.send("delta", { text: reply });
      await ch.send("done", { status: "complete" });
      await ch.close();
    })());
    return ch.response();
  }

  let regenerateNote = "";
  let replacedMessageId: string | null = null;
  let questionContent: string | null = null;
  if (decision.tool === "regenerate") {
    const lastIdx = history.map((m) => m.role).lastIndexOf("assistant");
    const prevUser = lastIdx > 0 ? history[lastIdx - 1] : undefined;
    if (lastIdx >= 0 && prevUser?.role === "user") {
      replacedMessageId = history[lastIdx]!.id || null;
      questionContent = prevUser.content;
      if (replacedMessageId) await db.delete(messages).where(eq(messages.id, replacedMessageId));
      history = history.slice(0, lastIdx - 1);
      regenerateNote = `\n\nThe user asked you to regenerate your previous answer. Give a fresh, improved answer${decision.modifier ? ` and follow this request: "${decision.modifier.slice(0, 200)}"` : ""}.`;
    }
  }
  if (isFreeProvider(provider)) await consumeFree(db, c.env, user.id);

  const userContent = questionContent ?? (body.attachment
    ? `${body.message}\n\n<attachment name="${body.attachment.name.replace(/"/g, "")}">\n${body.attachment.text}\n</attachment>`
    : body.message);

  // Attached files: new ones from this message, plus earlier files in the conversation for follow-ups.
  const fileRows = await loadAttachments(db, user.id, body.attachmentIds ?? [], incognito ? null : conversation.id);
  const newIds = new Set(body.attachmentIds ?? []);
  // Text-only models can't see images: a server vision model describes them first (and transcribes
  // any text), and the description is saved so follow-up questions about the image work too.
  const vision = supportsVision(provider, model);
  let imageNote = "";
  if (!vision) {
    const pending = fileRows.filter((r) => r.kind === "image" && r.imageData && !r.text && newIds.has(r.id)).slice(0, 4);
    if (pending.length) {
      const described = await Promise.all(pending.map((r) => describeImage(c.env, { mime: r.mime, data: r.imageData! }, body.message, c.req.raw.signal)));
      await Promise.all(pending.map(async (r, i) => {
        const d = described[i];
        if (!d) return;
        r.text = d;
        if (!incognito) await db.update(attachments).set({ text: d, meta: { ...r.meta, describedBy: "vision" } }).where(eq(attachments.id, r.id));
      }));
      if (described.some((d) => !d)) {
        imageNote = "\n\n## Attached image\nThe user attached an image, but it couldn't be read on this server right now. Say so plainly and suggest switching to a model that can see images (for example Gemini) or describing it in words. Don't claim nothing was attached.";
      }
    }
  }

  const inserted = incognito ? [{ id: "" }, { id: "" }] : await db.insert(messages).values([
    ...(questionContent ? [] : [{ conversationId: conversation.id, userId: user.id, role: "user", content: userContent }]),
    { conversationId: conversation.id, userId: user.id, role: "assistant", content: "", provider, model, status: "streaming" },
  ]).returning({ id: messages.id });
  const assistantRow = inserted[inserted.length - 1];
  if (!incognito && !questionContent && newIds.size) {
    await db.update(attachments).set({ conversationId: conversation.id, messageId: inserted[0]!.id })
      .where(and(inArray(attachments.id, [...newIds]), eq(attachments.userId, user.id)));
  }

  // Explicit teaching ("remember that…", "always…") applies immediately (never in incognito):
  // to the agent's memory in agent chats, otherwise to the user's personal memory in Neon.
  const memSettings = incognito ? { enabled: false, auto: false } : await memorySettings(db, user.id);
  const instruction = !questionContent && !incognito ? explicitInstruction(body.message) : null;
  if (agent && instruction) {
    await saveLearned(db, c.env, agent, { content: instruction, category: "instruction", reason: "You asked me to remember this.", confidence: 1, source: "explicit", explicit: true });
  } else if (instruction && memSettings.enabled) {
    await rememberForUser(db, c.env, user.id, { content: instruction, category: "instruction", source: "explicit", reason: "You asked me to remember this." });
  }

  const retrievalQuery = questionContent ?? decision.standalone ?? body.message;
  const [ctx, web, repoSearch, personal] = await Promise.all([
    agent ? retrieveContext(db, c.env, agent, retrievalQuery) : Promise.resolve<LearnedContext>({ memories: [], knowledge: [], examples: [] }),
    decision.tool === "web_search" ? webSearch(decision.query ?? body.message, { env: c.env }).catch(() => ({ results: [], query: decision.query ?? "", note: "Web search failed." })) : Promise.resolve(null),
    decision.tool === "github_search"
      ? githubToken(db, c.env, user.id).then((token) => searchRepos(decision.query ?? body.message, { count: decision.count, language: decision.language, token }))
        .catch((e: unknown) => ({ results: [] as RepoResult[], query: decision.query ?? "", broadened: false, error: e instanceof Error ? e.message : "GitHub search failed." }))
      : Promise.resolve(null),
    memSettings.enabled ? recallUserMemories(db, c.env, user.id, retrievalQuery, agent ? 4 : 8) : Promise.resolve([] as string[]),
  ]);
  if (web?.results.length) ctx.web = web.results;
  const files = formatFiles(fileRows, retrievalQuery, newIds, vision);
  const repoBlock = repoSearch
    ? repoSearch.results.length
      ? `\n\n## GitHub repositories (live from GitHub search)\nThe user asked for repositories. Present these ${repoSearch.results.length} as a numbered list: **[owner/name](url)** · ★ stars · language, then one line on what it does and who it suits. Use only these repos and their real links; never invent repositories.\n${formatRepos(repoSearch.results)}`
      : `\n\n## GitHub search\nGitHub returned no repositories for this search${"error" in repoSearch ? ` (${repoSearch.error})` : ""}. Say so plainly and suggest better search terms. Do not invent repositories.`
    : "";
  const personalBlock = personal.length ? `\n\n## What you know about the user (their saved memory)\nUse it when relevant; don't mention it unprompted:\n${personal.map((m) => `- ${m}`).join("\n")}` : "";
  const system = (agent ? buildSystemPrompt(agent, ctx) : `${DEFAULT_SYSTEM}\n\n${buildSystemPrompt({ name: "Rabbit AI", systemPrompt: " " }, ctx).trim()}`)
    + personalBlock + repoBlock + `\n\n${FORMAT_GUIDE}` + (files.text ? `\n\n${FILES_GUIDE}\n${files.text}` : "") + imageNote + regenerateNote;
  const prompt: ChatMessage[] = [
    { role: "system", content: system },
    ...history.map((m) => ({ role: m.role as ChatMessage["role"], content: m.content })),
    { role: "user", content: userContent, images: files.images.length ? files.images : undefined },
  ];
  const sources = {
    knowledge: [...new Map(ctx.knowledge.map((k, i) => [k.sourceId, { id: i + 1, title: k.title }])).values()],
    web: (web?.results ?? []).map((r, i) => ({ id: `W${i + 1}`, title: r.title, url: r.url, domain: r.domain, favicon: r.favicon, snippet: r.snippet.slice(0, 220) })),
    search: web ? { query: web.query, decidedBy: decision.via } : null,
    learned: instruction ? [instruction] : [],
    repos: repoSearch ? repoSearch.results : [],
    repoSearch: repoSearch ? { query: decision.query ?? "", count: decision.count ?? 5, language: decision.language ?? null, broadened: repoSearch.broadened, error: "error" in repoSearch ? repoSearch.error : null } : null,
    note: web?.note ?? null,
    tool: decision.tool === "regenerate" && replacedMessageId ? { name: "regenerate", replacedMessageId, modifier: decision.modifier ?? null } : null,
  };

  const ch = sseChannel(c.req.raw.signal);
  const task = (async () => {
    const started = Date.now();
    let text = "";
    let status: "complete" | "stopped" | "error" = "complete";
    let error = "";
    await ch.send("meta", { conversationId: incognito ? null : conversation.id, messageId: assistantRow!.id || null, userMessageId: !questionContent && !incognito ? inserted[0]!.id : null, provider, model, title: conversation.title, incognito });
    if (files.used.length) await ch.send("files", { used: files.used });
    if (sources.tool) await ch.send("tool", sources.tool);
    if (sources.knowledge.length || sources.web.length || sources.learned.length || sources.note || sources.search || sources.repoSearch) await ch.send("sources", sources);
    try {
      for await (const delta of adapter.stream({ model, messages: prompt, temperature: agent?.temperature ?? 0.7, signal: ch.abort.signal }, creds)) {
        text += delta;
        await ch.send("delta", { text: delta });
        if (ch.clientGone) {
          status = "stopped";
          break;
        }
      }
    } catch (err) {
      if (ch.clientGone || ch.abort.signal.aborted) status = "stopped";
      else {
        status = "error";
        error = safeErrorMessage(err, adapter.label);
        console.error(`chat stream failed provider=${provider}`, err instanceof Error ? err.name : "unknown");
      }
    }
    if (!incognito) {
      await db.update(messages).set({ content: text, status, usage: { sources } }).where(eq(messages.id, assistantRow!.id));
      await db.update(conversations).set({ updatedAt: new Date() }).where(eq(conversations.id, conversation.id));
    }
    await db.insert(usageLogs).values({ userId: user.id, agentId: agent?.id, source: "app", provider, model, status, durationMs: Date.now() - started });
    if (status === "error") await ch.send("error", { message: error });
    else await ch.send("done", { status });
    await ch.close();

    if (!incognito && !agent && memSettings.enabled && memSettings.auto && status === "complete") {
      const [{ n } = { n: 0 }] = await db.select({ n: count() }).from(messages).where(and(eq(messages.conversationId, conversation.id), eq(messages.role, "user")));
      if (n % 4 === 1) {
        await learnFromChat(db, c.env, user.id, [...history.slice(-4), { role: "user", content: body.message }, { role: "assistant", content: text.slice(0, 1200) }])
          .catch(() => console.error("personal memory extraction failed"));
      }
    }
    if (!incognito && agent?.learningEnabled && agent.memoryEnabled && agent.learningMode !== "manual" && status === "complete") {
      const [{ n } = { n: 0 }] = await db.select({ n: count() }).from(messages)
        .where(and(eq(messages.conversationId, conversation.id), eq(messages.role, "user")));
      if (n % 4 === 0) {
        const transcript: ChatMessage[] = [...history.slice(-6).map((m) => ({ role: m.role as ChatMessage["role"], content: m.content })), { role: "user", content: userContent }, { role: "assistant", content: text }];
        await extractMemories(db, c.env, agent, transcript).catch(() => console.error("memory extraction failed"));
      }
    }
  })();
  c.executionCtx.waitUntil(task);
  return ch.response();
});

chat.get("/conversations/:id/messages", async (c) => {
  const db = c.get("db");
  const id = c.req.param("id");
  const [conv] = await db.select().from(conversations)
    .where(and(eq(conversations.id, id), eq(conversations.userId, c.get("user").id))).limit(1);
  if (!conv) throw new HttpError(404, "Conversation not found");
  if (conv.locked && !(await verifyUnlockToken(c.env.BETTER_AUTH_SECRET, c.get("user").id, c.req.header("x-chat-unlock")))) {
    return c.json({ error: "This chat is locked.", locked: true }, 403);
  }
  const [rows, files] = await Promise.all([
    db.select().from(messages).where(eq(messages.conversationId, id)).orderBy(asc(messages.createdAt)).limit(500),
    db.select({ id: attachments.id, messageId: attachments.messageId, name: attachments.name, kind: attachments.kind, mime: attachments.mime, size: attachments.size, status: attachments.status })
      .from(attachments).where(eq(attachments.conversationId, id)),
  ]);
  return c.json({ conversation: conv, messages: rows.map((m) => ({ ...m, attachments: files.filter((f) => f.messageId === m.id) })) });
});

type FileRow = typeof attachments.$inferSelect;

async function loadAttachments(db: DB, userId: string, ids: string[], conversationId: string | null): Promise<FileRow[]> {
  const fresh = ids.length
    ? await db.select().from(attachments).where(and(inArray(attachments.id, ids), eq(attachments.userId, userId), eq(attachments.status, "ready")))
    : [];
  if (ids.length && fresh.length !== new Set(ids).size) throw new HttpError(404, "One of the attached files wasn't found or isn't ready.");
  const earlier = conversationId
    ? await db.select().from(attachments).where(and(eq(attachments.conversationId, conversationId), eq(attachments.userId, userId), eq(attachments.status, "ready")))
      .orderBy(desc(attachments.createdAt)).limit(5)
    : [];
  // Earlier images come along only once described, so follow-ups ("what does the second line say?") work.
  return [...fresh, ...earlier.filter((e) => !ids.includes(e.id) && (e.kind !== "image" || Boolean(e.text)))];
}

/** Files become compact, query-focused context (~6k tokens max); images go to vision models. */
export function formatFiles(rows: FileRow[], query: string, newIds: Set<string>, vision = true): { text: string; images: ImagePart[]; used: string[] } {
  const docs = rows.filter((r) => r.text);
  const budget = Math.max(3000, Math.floor(24_000 / Math.max(1, docs.length)));
  const text = docs.map((r) => {
    const body = r.text!.length > budget ? compress(r.text!, query, budget) : r.text!;
    const pages = typeof r.meta.pages === "number" ? ` pages="${r.meta.pages}"` : "";
    return `<file name="${r.name.replace(/"/g, "'")}" type="${r.kind}"${pages}>\n${body.replace(/<\/?file[^>]*>/g, "")}\n</file>`;
  }).join("\n");
  // Vision models get the pixels; text-only models get the description (in the <file> blocks above).
  const images = vision ? rows.filter((r) => r.kind === "image" && r.imageData && newIds.has(r.id)).map((r) => ({ mime: r.mime, data: r.imageData! })) : [];
  return { text, images, used: rows.map((r) => r.name) };
}

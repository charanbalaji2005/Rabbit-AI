// Signed-in features: model + agent selection, history, profile, and the interactive chat.
import { stdin, stdout } from "node:process";
import { readFileSync } from "node:fs";
import * as config from "./config.mjs";
import { app, appJson, sse } from "./api.mjs";
import { logout } from "./auth.mjs";
import {
  banner, box, brand, c, CliError, effectsOn, fail, gradient, info, markdownStream, ok, prompt, rule, select, setEffects, spinner, teal, warn,
} from "./ui.mjs";

/** Provider id of the server's Groq-powered free models. */
export const GROQ = "free";
const PROVIDER_ICON = { "free": "◆", "free-gemini": "◆", "free-openai": "◆", nexora: "✦", openai: "●", anthropic: "▲", gemini: "◇", deepseek: "◈", groq: "■", openrouter: "◎", mistral: "▼", xai: "✕" };

/* ---------------- models ---------------- */

export async function fetchModels() {
  return appJson("/models");
}

/** First usable model: the saved one if still available, else the server's first available (free) model. */
export async function resolveModel() {
  const saved = config.load().model;
  const cat = await fetchModels();
  const avail = cat.models.filter((m) => m.available);
  const hit = saved && avail.find((m) => m.id === saved.id && m.provider === saved.provider);
  // Groq (the server's free "free" provider) is the default AI; its first model is GROQ_DEFAULT_MODEL.
  const m = hit ?? avail.find((x) => x.provider === GROQ) ?? avail[0];
  if (!m) fail("No models are available. Add a provider key in the Rabbit AI app (Settings → API keys).");
  return { provider: m.provider, id: m.id, name: m.name, catalog: cat };
}

export async function pickModel(current) {
  const stop = spinner("loading models");
  let cat;
  try { cat = await fetchModels(); } finally { stop(); }
  const label = (p) => cat.providers.find((x) => x.id === p)?.label ?? p;
  const groqDefault = cat.models.find((m) => m.provider === GROQ);
  const sorted = [...cat.models].sort((a, b) => Number(b.available) - Number(a.available) || Number(b.provider === GROQ) - Number(a.provider === GROQ));
  const items = sorted.map((m) => ({
    value: m,
    label: `${PROVIDER_ICON[m.provider] ?? "•"} ${m.name}${m === groqDefault ? "  ★ default" : ""}`,
    hint: m.available ? `${label(m.provider)} · ${m.description ?? ""}`.slice(0, 60) : `${label(m.provider)} · add a key in the app`,
    disabled: !m.available,
  }));
  const initial = Math.max(0, sorted.findIndex((m) => current && m.id === current.id && m.provider === current.provider));
  if (cat.free?.enabled) console.log(c.dim(`  Free messages left today: ${cat.free.remaining}/${cat.free.dailyLimit}`));
  const m = await select("Choose a model", items, { initial });
  if (!m) return null;
  config.save({ model: { provider: m.provider, id: m.id, name: m.name } });
  return { provider: m.provider, id: m.id, name: m.name };
}

export async function modelsCommand(arg) {
  if (arg === "list" || !stdout.isTTY) {
    const cat = await fetchModels();
    for (const m of cat.models) {
      console.log(`${m.available ? c.green("●") : c.gray("○")} ${m.name.padEnd(28)} ${c.dim(`${m.provider}/${m.id}`)}`);
    }
    return;
  }
  const m = await pickModel(config.load().model);
  if (m) ok(`Default model: ${gradient(m.name)}`);
}

/* ---------------- agents ---------------- */

export async function pickAgent(current) {
  const stop = spinner("loading agents");
  let agents;
  try { ({ agents } = await appJson("/agents")); } finally { stop(); }
  const items = [
    { value: { id: null }, label: "✧ No agent — just the model", hint: "plain chat" },
    ...agents.map((a) => ({ value: a, label: `◉ ${a.name}`, hint: `${a.model}${a.knowledgeCount ? ` · ${a.knowledgeCount} sources` : ""}` })),
  ];
  if (!agents.length) console.log(c.dim("  You don’t have agents yet — create one in the Rabbit AI app."));
  const initial = Math.max(0, items.findIndex((i) => i.value.id && i.value.id === current?.id));
  const a = await select("Chat with which agent?", items, { initial });
  if (!a) return undefined;
  const agent = a.id ? { id: a.id, name: a.name, model: a.model } : null;
  config.save({ agent: agent ?? undefined });
  return agent;
}

export async function agentsCommand() {
  if (!stdout.isTTY) {
    const { agents } = await appJson("/agents");
    for (const a of agents) console.log(`${a.id}  ${a.name}  ${c.dim(`${a.provider}/${a.model}`)}`);
    return;
  }
  const a = await pickAgent(config.load().agent);
  if (a !== undefined) ok(a ? `Default agent: ${gradient(a.name)}` : "No default agent.");
}

/* ---------------- history ---------------- */

const ago = (d) => {
  const s = (Date.now() - new Date(d).getTime()) / 1000;
  return s < 60 ? "just now" : s < 3600 ? `${Math.floor(s / 60)}m ago` : s < 86400 ? `${Math.floor(s / 3600)}h ago` : `${Math.floor(s / 86400)}d ago`;
};

export async function pickConversation() {
  const stop = spinner("loading history");
  let list;
  try { ({ conversations: list } = await appJson("/conversations?limit=40")); } finally { stop(); }
  if (!list.length) { info("No saved chats yet."); return null; }
  return select("Continue which chat?", list.map((cv) => ({
    value: cv,
    label: `${cv.pinned ? "★ " : ""}${cv.title}`,
    hint: `${cv.agentName ?? cv.model ?? ""} · ${ago(cv.updatedAt)}`,
  })));
}

async function showRecent(convId, n = 6) {
  const { messages } = await appJson(`/conversations/${convId}/messages`);
  const recent = messages.filter((m) => m.content?.trim()).slice(-n);
  if (messages.length > recent.length) console.log(c.dim(`  … ${messages.length - recent.length} earlier messages`));
  for (const m of recent) {
    if (m.role === "user") console.log(`${teal("you ›")} ${m.content}`);
    else {
      stdout.write(`${brand("rabbit ›")} `);
      const md = markdownStream();
      md.write(m.content);
      md.end();
      stdout.write("\n");
    }
  }
  return messages.filter((m) => m.role === "user" || m.role === "assistant").map((m) => ({ role: m.role, content: m.content }));
}

export async function historyCommand() {
  const cv = await pickConversation();
  if (cv) await chat({ resume: cv });
}

/* ---------------- account ---------------- */

export async function whoami() {
  const [p, cat] = await Promise.all([appJson("/profile"), fetchModels().catch(() => null)]);
  const cfg = config.load();
  const lines = [
    `${c.dim("name   ")} ${c.bold(p.user.name || "—")}`,
    `${c.dim("email  ")} ${p.user.email}`,
    `${c.dim("since  ")} ${new Date(p.user.createdAt).toLocaleDateString()}`,
    `${c.dim("agents ")} ${p.stats.agents}   ${c.dim("chats")} ${p.stats.conversations}   ${c.dim("keys")} ${p.stats.keys}`,
    `${c.dim("model  ")} ${cfg.model?.name ?? "Groq (default)"}`,
    `${c.dim("agent  ")} ${cfg.agent?.name ?? "none"}`,
  ];
  if (cat?.free?.enabled) lines.push(`${c.dim("free   ")} ${cat.free.remaining}/${cat.free.dailyLimit} messages left today`);
  lines.push(`${c.dim("server ")} ${config.server()}`);
  console.log(box(lines, "Rabbit AI account"));
}

/* ---------------- chat ---------------- */

const CHAT_HELP = [
  ["/model", "switch model"],
  ["/agent", "switch agent (or none)"],
  ["/new", "start a fresh chat"],
  ["/history", "continue a saved chat"],
  ["/incognito", "toggle incognito (nothing saved)"],
  ["/web on|off|auto", "web search for answers"],
  ["/file <path>", "attach a text file to your next message"],
  ["/effects", "toggle animations"],
  ["/clear", "clear the screen"],
  ["/whoami", "account and usage"],
  ["/logout", "sign out and quit"],
  ["/exit", "quit (Ctrl+C also works)"],
];

function statusLine(s) {
  const parts = [
    `${brand("●")} ${s.user?.name || s.user?.email || "signed in"}`,
    s.agent ? `agent ${gradient(s.agent.name)}` : `model ${gradient(s.model.name)}`,
    s.incognito ? c.yellow("incognito") : null,
    s.web !== undefined ? `web ${s.web ? "on" : "off"}` : null,
    s.convId ? c.dim(s.title ? `“${s.title.slice(0, 28)}”` : "saved") : c.dim("new chat"),
  ].filter(Boolean);
  return parts.join(c.gray("  ·  "));
}

async function send(state, message) {
  const body = {
    message,
    ...(state.agent ? { agentId: state.agent.id } : { provider: state.model.provider, model: state.model.id }),
    ...(state.convId && !state.incognito ? { conversationId: state.convId } : {}),
    ...(state.incognito ? { incognito: true, history: state.history.slice(-20) } : {}),
    ...(state.web !== undefined ? { webSearch: state.web } : {}),
    ...(state.attachment ? { attachment: state.attachment } : {}),
  };
  const ac = new AbortController();
  const onSig = () => ac.abort();
  process.once("SIGINT", onSig);
  let stop = spinner(state.agent ? `${state.agent.name} is thinking` : "thinking");
  let answer = "";
  let md;
  let sources;
  const started = Date.now();
  try {
    const res = await app("/chat", { method: "POST", body, signal: ac.signal, headers: { Accept: "text/event-stream" } });
    for await (const ev of sse(res)) {
      if (ev.event === "meta") {
        if (!state.incognito && ev.data.conversationId) state.convId = ev.data.conversationId;
        if (ev.data.title) state.title = ev.data.title;
      } else if (ev.event === "delta") {
        if (!md) {
          stop();
          stdout.write(`${brand("rabbit ›")} `);
          md = markdownStream();
        }
        answer += ev.data.text;
        md.write(ev.data.text);
      } else if (ev.event === "sources") sources = ev.data;
      else if (ev.event === "tool" && ev.data?.url) sources = { ...(sources ?? {}), link: ev.data.url };
      else if (ev.event === "error") { stop(); md?.end(); warn(ev.data?.message ?? "The model returned an error."); return; }
      else if (ev.event === "done") break;
    }
  } catch (e) {
    stop();
    if (e?.name === "AbortError") { md?.end(); stdout.write(`\n${c.dim("  (stopped)")}\n`); }
    else throw e;
  } finally {
    stop();
    process.off("SIGINT", onSig);
  }
  md?.end();
  if (!answer.endsWith("\n")) stdout.write("\n");
  const meta = [];
  const web = sources?.web?.length ? sources.web.map((w) => w.url ?? w.title).filter(Boolean).slice(0, 3) : [];
  if (sources?.knowledge?.length) meta.push(`${sources.knowledge.length} knowledge sources`);
  if (web.length) meta.push(`web: ${web.join(", ")}`);
  if (sources?.link) meta.push(`link: ${sources.link}`);
  meta.push(`${((Date.now() - started) / 1000).toFixed(1)}s`);
  console.log(c.dim(`  ${meta.join(" · ")}`));
  console.log();
  state.history.push({ role: "user", content: message }, { role: "assistant", content: answer });
  state.attachment = undefined;
}

export async function chat(opts = {}) {
  const cfg = config.load();
  if (cfg.effects === false) setEffects(false);
  const state = {
    user: cfg.session?.user,
    model: null,
    agent: opts.agent === null ? null : cfg.agent ?? null,
    convId: null,
    title: null,
    incognito: Boolean(opts.incognito),
    web: undefined,
    history: [],
    attachment: undefined,
  };
  const stop = spinner("connecting");
  try {
    state.model = opts.model ?? await resolveModel();
  } finally { stop(); }

  if (!opts.quiet) await banner(`signed in as ${state.user?.name || state.user?.email || "you"}`);
  if (opts.resume) {
    state.convId = opts.resume.id;
    state.title = opts.resume.title;
    console.log(rule(opts.resume.title));
    state.history = await showRecent(opts.resume.id);
  }
  console.log(statusLine(state));
  console.log(c.dim("Type a message, or /help for commands.\n"));

  for (;;) {
    const raw = await prompt(`${teal("you ›")} `);
    if (raw === null) break; // Ctrl+C / Ctrl+D
    const q = raw.trim();
    if (!q) continue;
    if (q.startsWith("/")) {
      const [cmd, ...rest] = q.split(/\s+/);
      const arg = rest.join(" ");
      try {
        if (cmd === "/exit" || cmd === "/quit") break;
        else if (cmd === "/help") console.log(CHAT_HELP.map(([k, v]) => `  ${brand(k.padEnd(18))} ${c.dim(v)}`).join("\n"));
        else if (cmd === "/model") {
          const m = await pickModel(state.model);
          if (m) { state.model = m; if (state.agent) { state.agent = null; config.save({ agent: undefined }); info("Agent turned off so the model you picked is used."); } }
        } else if (cmd === "/agent") {
          const a = await pickAgent(state.agent);
          if (a !== undefined) state.agent = a;
        } else if (cmd === "/new") { state.convId = null; state.title = null; state.history = []; ok("New chat."); }
        else if (cmd === "/history") {
          const cv = await pickConversation();
          if (cv) { state.convId = cv.id; state.title = cv.title; state.incognito = false; console.log(rule(cv.title)); state.history = await showRecent(cv.id); }
        } else if (cmd === "/incognito") {
          state.incognito = !state.incognito;
          if (state.incognito) { state.convId = null; state.history = []; }
          ok(state.incognito ? "Incognito on — nothing is saved and agents don’t learn." : "Incognito off.");
        } else if (cmd === "/web") {
          state.web = arg === "on" ? true : arg === "off" ? false : arg === "auto" ? undefined : state.web === true ? false : true;
          ok(`Web search: ${state.web === undefined ? "auto" : state.web ? "on" : "off"}.`);
        } else if (cmd === "/file") {
          if (!arg) { warn("Usage: /file <path>"); continue; }
          const text = readFileSync(arg, "utf8").slice(0, 200_000);
          state.attachment = { name: arg.split(/[\\/]/).pop().slice(0, 200), text };
          ok(`Attached ${state.attachment.name} (${text.length.toLocaleString()} chars) to your next message.`);
        } else if (cmd === "/effects") {
          const on = !effectsOn();
          setEffects(on);
          config.save({ effects: on });
          ok(`Effects ${on ? "on" : "off"}.`);
        } else if (cmd === "/clear") { stdout.write("\x1b[2J\x1b[H"); }
        else if (cmd === "/whoami") await whoami();
        else if (cmd === "/logout") { await logout(); return; }
        else warn(`Unknown command ${cmd}. Type /help.`);
      } catch (e) {
        if (e instanceof CliError || e?.code === "ENOENT") warn(e.message);
        else throw e;
      }
      if (["/model", "/agent", "/incognito", "/web", "/history", "/new"].includes(cmd)) console.log(statusLine(state));
      continue;
    }
    try {
      await send(state, q);
    } catch (e) {
      if (e instanceof CliError) throw e; // session expired etc.
      warn(e.message ?? String(e));
    }
  }
  console.log(c.dim(`\nBye! ${brand("(\\(\\")}`));
  stdin.pause();
}

/** One-shot answer, pipe-friendly: `rabbit ask "q"` or `cat file | rabbit ask "summarise"`. */
export async function askOnce(question, { raw } = {}) {
  let q = question;
  if (!stdin.isTTY) {
    const piped = readFileSync(0, "utf8");
    q = q ? `${q}\n\n${piped}` : piped;
  }
  if (!q?.trim()) fail('Usage: rabbit ask "question"');
  const cfg = config.load();
  const model = await resolveModel();
  const body = cfg.agent ? { agentId: cfg.agent.id, message: q } : { provider: model.provider, model: model.id, message: q, incognito: true, history: [] };
  const res = await app("/chat", { method: "POST", body, headers: { Accept: "text/event-stream" } });
  const md = raw || !stdout.isTTY ? null : markdownStream();
  for await (const ev of sse(res)) {
    if (ev.event === "delta") (md ? md.write(ev.data.text) : stdout.write(ev.data.text));
    else if (ev.event === "error") fail(ev.data?.message ?? "The model returned an error.");
    else if (ev.event === "done") break;
  }
  md?.end();
  stdout.write("\n");
}

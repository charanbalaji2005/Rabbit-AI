#!/usr/bin/env node
// Rabbit AI CLI — zero dependencies, Node 18+.
import { argv, exit, stdout } from "node:process";
import * as config from "../lib/config.mjs";
import { ApiError, json } from "../lib/api.mjs";
import { login, logout } from "../lib/auth.mjs";
import { agentsCommand, askOnce, chat, historyCommand, modelsCommand, whoami } from "../lib/chat.mjs";
import { githubImport, keyAsk, keyWhoami, knowledgeAdd, knowledgePush, resumeGrade, setKey } from "../lib/agent-key.mjs";
import { banner, brand, c, CliError, gradient, ok, setEffects, spinner } from "../lib/ui.mjs";

const VERSION = "2.0.0";
const args = argv.slice(2);
const has = (f) => args.includes(f);
const flagValue = (name) => { const i = args.indexOf(`--${name}`); return i >= 0 ? args[i + 1] : undefined; };
const BOOL_FLAGS = new Set(["--json", "--raw", "--incognito", "--no-effects", "--web", "--google", "--github", "--email", "--quiet", "--help", "--version"]);
const positional = args.filter((a, i) => !a.startsWith("--") && !(i > 0 && args[i - 1].startsWith("--") && !BOOL_FLAGS.has(args[i - 1])));
const [cmd, sub, arg] = positional;

const cfg = config.load();
if (cfg.effects === false || has("--no-effects")) setEffects(false);

const section = (t) => `\n${gradient(t)}`;
const row = (k, v) => `  ${brand(k.padEnd(34))} ${c.dim(v)}`;
const HELP = [
  section("Account"),
  row("rabbit login", "sign in: browser, Google, GitHub, or email + password"),
  row("rabbit login --web", "open the Rabbit AI sign-in page in your browser"),
  row("rabbit login --google | --github", "browser sign-in with the website's Google / GitHub"),
  row("rabbit signup", "create a Rabbit AI account"),
  row("rabbit logout", "sign out on this machine"),
  row("rabbit whoami", "account, usage and defaults"),
  section("Chat"),
  row("rabbit", "start chatting (signs you in first if needed)"),
  row("rabbit chat [--incognito]", "interactive chat · /help inside for commands"),
  row("rabbit ask \"question\"", "one-off answer; pipes work: cat x | rabbit ask"),
  row("rabbit models [list]", "pick your default model"),
  row("rabbit agents", "pick your default agent"),
  row("rabbit history", "continue a saved chat"),
  section("Agent API key tools"),
  row("rabbit key", "save an agent API key (nx_live_…)"),
  row("rabbit knowledge push [dir]", "teach the agent from a repo (respects .gitignore)"),
  row("rabbit knowledge add <file>", "upload a PDF, DOCX or text file"),
  row("rabbit github import <owner/repo>", "import a GitHub repo"),
  row("rabbit resume grade <file>", "[--job jd.txt] [--github user] [--json]"),
  section("Settings"),
  row("rabbit effects on|off", "animations, gradients and spinners"),
  row("rabbit server [url]", "show or change the server"),
  row("rabbit status", "check the server is up"),
  "",
  c.dim(`  Config: ${config.CONFIG}  ·  env: RABBIT_SERVER, RABBIT_TOKEN, RABBIT_API_KEY, NO_COLOR`),
].join("\n");

async function ensureLogin() {
  if (config.sessionToken()) return;
  await banner("sign in to start");
  await login();
  console.log();
}

async function main() {
  if (has("--version") || cmd === "version") return console.log(`rabbit ${VERSION}`);
  if (has("--help") || cmd === "help") {
    await banner();
    return console.log(HELP);
  }
  switch (cmd) {
    case undefined:
      if (!stdout.isTTY) return console.log(HELP);
      if (!config.sessionToken()) await ensureLogin();
      return chat({ quiet: false });
    case "login": {
      const method = has("--web") ? "web" : has("--google") ? "google" : has("--github") ? "github" : has("--email") ? "email" : sub;
      if (config.sessionToken() && !method) {
        const who = cfg.session?.user;
        console.log(c.dim(`Already signed in as ${who?.email ?? "an account"}. Signing in again replaces it.`));
      }
      if (!method) await banner("sign in");
      return login(method);
    }
    case "signup": case "register":
      await banner("create your account");
      return login("signup");
    case "logout":
      return logout();
    case "whoami":
      if (config.sessionToken()) return whoami();
      if (config.agentKey()) return keyWhoami();
      throw new CliError("You’re not signed in. Run `rabbit login`.");
    case "chat":
      await ensureLogin();
      return chat({ incognito: has("--incognito"), quiet: has("--quiet") });
    case "ask": {
      const q = args.slice(1).filter((a) => a !== "--raw").join(" ");
      if (!config.sessionToken() && config.agentKey()) return keyAsk(q);
      if (!config.sessionToken()) throw new CliError("You’re not signed in. Run `rabbit login`.");
      return askOnce(q, { raw: has("--raw") });
    }
    case "models": case "model":
      return modelsCommand(sub);
    case "agents": case "agent":
      return agentsCommand();
    case "history":
      return historyCommand();
    case "key":
      return setKey();
    case "knowledge":
      return sub === "push" ? knowledgePush(arg) : sub === "add" ? knowledgeAdd(arg) : fail("Use `knowledge push [dir]` or `knowledge add <file>`");
    case "github":
      return sub === "import" ? githubImport(arg) : fail("Use `github import <owner/repo>`");
    case "resume":
      return sub === "grade" ? resumeGrade(arg) : fail("Use `resume grade <file>`");
    case "effects": {
      const on = sub === undefined ? cfg.effects === false : sub === "on";
      config.save({ effects: on });
      setEffects(on);
      if (on) await banner("effects on");
      return ok(`Effects ${on ? "on" : "off"}.`);
    }
    case "server":
      if (sub) {
        if (!/^https?:\/\//.test(sub)) fail("Give a full URL, e.g. https://rabbit-ai-api.onrender.com");
        config.save({ server: sub.replace(/\/+$/, ""), session: undefined });
        return ok(`Server set to ${sub}. Sign in again with \`rabbit login\`.`);
      }
      return console.log(config.server());
    case "status": {
      const stop = spinner("pinging server");
      const t = Date.now();
      try {
        const h = await json("/health");
        stop();
        ok(`${config.server()} is up ${c.dim(`(${Date.now() - t} ms${h.openModels ? ", open models on" : ""})`)}`);
      } finally { stop(); }
      console.log(config.sessionToken() ? `${brand("●")} signed in as ${cfg.session?.user?.email ?? "?"}` : c.dim("○ not signed in"));
      return;
    }
    default:
      fail(`Unknown command “${cmd}”. Run \`rabbit --help\`.`);
  }
}

function fail(msg) { throw new CliError(msg); }

try {
  await main();
} catch (e) {
  if (stdout.isTTY) stdout.write("\x1b[?25h");
  if (e instanceof CliError || e instanceof ApiError) {
    console.error(c.red(`✗ ${e.message}`));
    exit(1);
  }
  throw e;
}

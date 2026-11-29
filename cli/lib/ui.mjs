// Terminal UI: brand colours, the rabbit logo, spinners, menus and prompts. No dependencies.
import { emitKeypressEvents } from "node:readline";
import { createInterface } from "node:readline/promises";
import { stdin, stdout, env } from "node:process";

export const tty = Boolean(stdout.isTTY);
export const colorOn = tty && !("NO_COLOR" in env) && env.TERM !== "dumb";
let effects = true;
/** Animations (banner sweep, spinners, typing) — off for pipes, NO_COLOR and `rabbit effects off`. */
export const setEffects = (on) => { effects = Boolean(on); };
export const effectsOn = () => effects && colorOn;

const sgr = (open, close) => (s) => (colorOn ? `\x1b[${open}m${s}\x1b[${close}m` : String(s));
export const c = {
  bold: sgr(1, 22), dim: sgr(2, 22), italic: sgr(3, 23), underline: sgr(4, 24), inverse: sgr(7, 27),
  red: sgr(31, 39), green: sgr(32, 39), yellow: sgr(33, 39), cyan: sgr(36, 39), gray: sgr(90, 39),
};

// Brand gradient from the app's "Create Account" button: violet → indigo → teal.
const STOPS = [[139, 92, 246], [99, 102, 241], [168, 85, 247], [45, 212, 191]];
function mix(t) {
  t = ((t % 1) + 1) % 1;
  const seg = t * (STOPS.length - 1);
  const i = Math.min(Math.floor(seg), STOPS.length - 2);
  const f = seg - i;
  return STOPS[i].map((v, k) => Math.round(v + (STOPS[i + 1][k] - v) * f));
}
export const rgb = ([r, g, b]) => (s) => (colorOn ? `\x1b[38;2;${r};${g};${b}m${s}\x1b[39m` : String(s));
export const brand = rgb([139, 92, 246]);
export const teal = rgb([45, 212, 191]);

/** Paints text with the brand gradient, left to right (offset shifts it for animation). */
export function gradient(text, offset = 0, span) {
  if (!colorOn) return text;
  const chars = [...text];
  const width = span ?? Math.max(chars.length, 1);
  return chars.map((ch, i) => (ch === " " ? ch : `\x1b[38;2;${mix(i / width * 0.75 + offset).join(";")}m${ch}`)).join("") + "\x1b[39m";
}

const BUNNY = [
  "  (\\(\\    ",
  "  ( ^.^)  ",
  "  o_(\")(\")",
  "          ",
  "          ",
  "          ",
];
const WORD = [
  "██████╗  █████╗ ██████╗ ██████╗ ██╗████████╗",
  "██╔══██╗██╔══██╗██╔══██╗██╔══██╗██║╚══██╔══╝",
  "██████╔╝███████║██████╔╝██████╔╝██║   ██║   ",
  "██╔══██╗██╔══██║██╔══██╗██╔══██╗██║   ██║   ",
  "██║  ██║██║  ██║██████╔╝██████╔╝██║   ██║   ",
  "╚═╝  ╚═╝╚═╝  ╚═╝╚═════╝ ╚═════╝ ╚═╝   ╚═╝   ",
];
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/** The rabbit + RABBIT wordmark. With effects, the gradient sweeps across once. */
export async function banner(tagline = "agents that learn your way") {
  const wide = (stdout.columns ?? 80) >= 60;
  const lines = wide ? WORD.map((w, i) => `${BUNNY[i]}  ${w}`) : BUNNY.slice(0, 3).map((b, i) => (i === 1 ? `${b}  RABBIT AI` : b));
  const span = Math.max(...lines.map((l) => [...l].length));
  const paint = (off) => lines.map((l, i) => gradient(l, off + i * 0.03, span)).join("\n");
  stdout.write("\n");
  if (effectsOn()) {
    stdout.write("\x1b[?25l");
    for (let f = 0; f <= 14; f++) {
      stdout.write(paint(0.6 - f * 0.043));
      await sleep(28);
      if (f < 14) stdout.write(`\r\x1b[${lines.length - 1}A`);
    }
    stdout.write("\x1b[?25h");
  } else {
    stdout.write(paint(0));
  }
  stdout.write(`\n${" ".repeat(wide ? 12 : 2)}${c.dim(tagline)}\n\n`);
}

export function rule(label = "") {
  const w = Math.min(stdout.columns ?? 80, 80);
  const line = label ? `── ${label} ${"─".repeat(Math.max(0, w - label.length - 4))}` : "─".repeat(w);
  return c.gray(line);
}

/** Rounded box for status cards. */
export function box(lines, title) {
  const strip = (s) => s.replace(/\x1b\[[0-9;]*m/g, "");
  const inner = Math.max(...lines.map((l) => [...strip(l)].length), title ? [...title].length + 2 : 0);
  const top = title
    ? `${c.gray("╭─ ")}${gradient(title)}${c.gray(` ${"─".repeat(Math.max(0, inner - [...title].length - 1))}╮`)}`
    : c.gray(`╭${"─".repeat(inner + 2)}╮`);
  const body = lines.map((l) => `${c.gray("│")} ${l}${" ".repeat(inner - [...strip(l)].length)} ${c.gray("│")}`);
  return [top, ...body, c.gray(`╰${"─".repeat(inner + 2)}╯`)].join("\n");
}

export const ok = (msg) => console.log(`${c.green("✓")} ${msg}`);
export const warn = (msg) => console.log(`${c.yellow("!")} ${msg}`);
export const info = (msg) => console.log(`${brand("›")} ${msg}`);
export class CliError extends Error {}
export function fail(msg) { throw new CliError(msg); }

/** Animated "thinking" indicator; returns stop(). No-op without effects. */
export function spinner(label = "thinking") {
  if (!effectsOn()) return () => {};
  const frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"];
  const hops = ["(\\(\\ ", "(\\(\\ ", " (\\(\\", " (\\(\\"];
  let i = 0;
  stdout.write("\x1b[?25l");
  const draw = () => {
    stdout.write(`\r${gradient(`${hops[i % hops.length]} ${frames[i % frames.length]} ${label}…`, i * 0.04)}\x1b[K`);
    i++;
  };
  draw();
  const t = setInterval(draw, 80);
  let stopped = false;
  return () => {
    if (stopped) return;
    stopped = true;
    clearInterval(t);
    stdout.write("\r\x1b[K\x1b[?25h");
  };
}

/* ---------------- prompts ---------------- */

let keypressReady = false;
function rawInput() {
  if (!keypressReady) { emitKeypressEvents(stdin); keypressReady = true; }
  stdin.setRawMode(true);
  stdin.resume();
}
function restoreInput() {
  stdin.setRawMode(false);
  stdin.pause();
}

/** One line of input. Ctrl+C resolves to null. */
export async function prompt(question, { initial } = {}) {
  const rl = createInterface({ input: stdin, output: stdout, terminal: tty });
  const ac = new AbortController();
  rl.on("SIGINT", () => ac.abort());
  try {
    if (initial) rl.write(initial);
    return await rl.question(question, { signal: ac.signal });
  } catch {
    stdout.write("\n");
    return null;
  } finally {
    rl.close();
  }
}

/** Masked input (passwords). Ctrl+C resolves to null. */
export async function secret(question) {
  if (!tty) return prompt(question);
  stdout.write(question);
  rawInput();
  return new Promise((resolve) => {
    let value = "";
    const onKey = (str, key = {}) => {
      if (key.ctrl && key.name === "c") return done(null);
      if (key.name === "return" || key.name === "enter") return done(value);
      if (key.name === "backspace") {
        if (value) { value = [...value].slice(0, -1).join(""); stdout.write("\b \b"); }
        return;
      }
      if (str && !key.ctrl && !key.meta && str >= " ") { value += str; stdout.write(c.dim("•".repeat([...str].length))); }
    };
    const done = (v) => {
      stdin.off("keypress", onKey);
      restoreInput();
      stdout.write("\n");
      resolve(v);
    };
    stdin.on("keypress", onKey);
  });
}

/**
 * Arrow-key menu. items: [{ label, value, hint?, disabled? }]. Returns the value, or null on Esc/Ctrl+C.
 * Falls back to a numbered list when stdin isn't a terminal.
 */
export async function select(title, items, { initial = 0, pageSize = 10 } = {}) {
  if (!items.length) return null;
  if (!tty || !stdin.isTTY) {
    console.log(c.bold(title));
    items.forEach((it, i) => console.log(`  ${i + 1}. ${it.label}${it.hint ? c.dim(`  ${it.hint}`) : ""}`));
    const n = Number(await prompt("Choose a number: "));
    const it = items[n - 1];
    return it && !it.disabled ? it.value : null;
  }
  let idx = Math.max(0, Math.min(initial, items.length - 1));
  if (items[idx].disabled) idx = Math.max(0, items.findIndex((x) => !x.disabled));
  let drawn = 0;
  const render = () => {
    if (drawn) stdout.write(`\x1b[${drawn}A\r\x1b[J`);
    const start = Math.max(0, Math.min(idx - Math.floor(pageSize / 2), items.length - pageSize));
    const view = items.slice(start, start + pageSize);
    const out = [`${brand("?")} ${c.bold(title)} ${c.dim("↑↓ move · enter select · esc cancel")}`];
    view.forEach((it, j) => {
      const on = start + j === idx;
      const label = it.disabled ? c.dim(it.label) : on ? gradient(it.label) : it.label;
      out.push(`${on ? brand("❯") : " "} ${label}${it.hint ? `  ${c.dim(it.hint)}` : ""}`);
    });
    if (items.length > pageSize) out.push(c.dim(`  ${idx + 1}/${items.length}`));
    stdout.write(`${out.join("\n")}\n`);
    drawn = out.length;
  };
  stdout.write("\x1b[?25l");
  rawInput();
  render();
  return new Promise((resolve) => {
    const move = (d) => {
      for (let n = 0; n < items.length; n++) {
        idx = (idx + d + items.length) % items.length;
        if (!items[idx].disabled) break;
      }
      render();
    };
    const onKey = (_s, key = {}) => {
      if ((key.ctrl && key.name === "c") || key.name === "escape" || key.name === "q") return done(null);
      if (key.name === "up" || key.name === "k") return move(-1);
      if (key.name === "down" || key.name === "j" || key.name === "tab") return move(1);
      if (key.name === "return" || key.name === "enter") return done(items[idx].value, items[idx].label);
    };
    const done = (v, label) => {
      stdin.off("keypress", onKey);
      restoreInput();
      stdout.write(`\x1b[${drawn}A\r\x1b[J\x1b[?25h`);
      stdout.write(`${v === null ? c.dim("✗") : c.green("✓")} ${c.bold(title)} ${v === null ? c.dim("cancelled") : c.dim(label)}\n`);
      resolve(v);
    };
    stdin.on("keypress", onKey);
  });
}

export async function confirm(question, def = true) {
  const a = (await prompt(`${brand("?")} ${question} ${c.dim(def ? "(Y/n)" : "(y/N)")} `))?.trim().toLowerCase();
  if (a === null || a === undefined) return false;
  return a === "" ? def : a.startsWith("y");
}

/**
 * Streams Markdown to the terminal: headings, **bold**, `inline code` and fenced code are styled
 * as they arrive; markers are hidden. Call write(text) per chunk and end() at the finish.
 */
export function markdownStream(out = stdout) {
  let pending = "";
  let lineStart = true;
  let fence = false;
  let heading = false;
  let bold = false;
  let code = false;
  const style = (s) => {
    if (!colorOn) return s;
    if (fence) return teal(s);
    let r = s;
    if (code) r = `\x1b[38;2;45;212;191m${r}\x1b[39m`;
    if (bold || heading) r = `\x1b[1m${r}\x1b[22m`;
    if (heading) r = gradient(s);
    return r;
  };
  const emit = (s) => { if (s) out.write(style(s)); };
  const step = (final) => {
    while (pending.length) {
      const ch = pending[0];
      if (lineStart && pending.startsWith("```")) {
        const nl = pending.indexOf("\n");
        if (nl < 0 && !final) return;
        const lang = pending.slice(3, nl < 0 ? undefined : nl).trim();
        fence = !fence;
        if (fence) out.write(c.gray(`  ┌─ ${lang || "code"}\n`));
        else out.write(c.gray("  └─\n"));
        pending = nl < 0 ? "" : pending.slice(nl + 1);
        lineStart = true;
        continue;
      }
      if (lineStart && ch === "`" && pending.length < 3 && !final) return; // could be a fence
      if (fence) {
        if (lineStart) { out.write(c.gray("  │ ")); }
        const nl = pending.indexOf("\n");
        const chunk = nl < 0 ? pending : pending.slice(0, nl + 1);
        emit(chunk);
        pending = pending.slice(chunk.length);
        lineStart = nl >= 0;
        continue;
      }
      if (lineStart && ch === "#") {
        const m = pending.match(/^#{1,6}( |$)/);
        if (!m && !final && /^#*$/.test(pending)) return;
        if (m && (m[1] === " " || final)) { heading = true; pending = pending.slice(m[0].length); lineStart = false; continue; }
      }
      if (ch === "*") {
        if (pending.length < 2 && !final) return;
        if (pending.startsWith("**")) { bold = !bold; pending = pending.slice(2); lineStart = false; continue; }
      }
      if (ch === "`") { code = !code; pending = pending.slice(1); lineStart = false; continue; }
      if (ch === "\n") {
        heading = false; bold = false; code = false;
        out.write("\n");
        pending = pending.slice(1);
        lineStart = true;
        continue;
      }
      // Plain run up to the next special character.
      const m = pending.match(/^[^*`\n#]+|^#/);
      const run = m ? m[0] : ch;
      emit(run);
      pending = pending.slice(run.length);
      lineStart = false;
    }
  };
  return {
    write(text) { pending += text; step(false); },
    end() { step(true); if (fence) out.write(c.gray("  └─\n")); fence = false; },
  };
}

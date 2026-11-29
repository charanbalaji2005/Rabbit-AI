import { strFromU8, unzipSync } from "fflate";
import { HttpError } from "../lib/errors";
import { decodeEntities, docxToText, htmlToText } from "./extract";

export const MAX_FILE_BYTES = 10 * 1024 * 1024;
export const MAX_IMAGE_BYTES = 4 * 1024 * 1024;
const MAX_TEXT = 300_000;

const CODE = /\.(js|mjs|cjs|ts|jsx|tsx|py|java|kt|cpp|cc|c|h|hpp|cs|go|rs|rb|php|swift|dart|html|css|scss|sql|ya?ml|xml|sh|toml|ini|vue|svelte)$/i;
const TEXT = /\.(txt|md|markdown|rst|log)$/i;

export interface Processed {
  kind: "document" | "data" | "image" | "code" | "archive";
  mime: string;
  text?: string;
  imageData?: string;
  meta: Record<string, unknown>;
}

const starts = (b: Uint8Array, sig: number[]) => sig.every((v, i) => b[i] === v);
const b64 = (bytes: Uint8Array) => {
  let s = "";
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(s);
};

/** RFC 4180 CSV parser (quotes, escaped quotes, CRLF). Exported for tests. */
export function parseCsv(src: string, maxRows = 5000): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let cell = "";
  let q = false;
  for (let i = 0; i < src.length && rows.length < maxRows; i++) {
    const ch = src[i]!;
    if (q) {
      if (ch === '"' && src[i + 1] === '"') { cell += '"'; i++; } else if (ch === '"') q = false; else cell += ch;
    } else if (ch === '"') q = true;
    else if (ch === ",") { row.push(cell); cell = ""; }
    else if (ch === "\n" || ch === "\r") {
      if (ch === "\r" && src[i + 1] === "\n") i++;
      row.push(cell); rows.push(row); row = []; cell = "";
    } else cell += ch;
  }
  if (cell || row.length) { row.push(cell); rows.push(row); }
  return rows.filter((r) => r.some((c) => c.trim()));
}

const colIndex = (ref: string) => [...ref.replace(/\d+/g, "")].reduce((n, ch) => n * 26 + ch.charCodeAt(0) - 64, 0) - 1;

/** Minimal XLSX reader: shared strings, inline strings, numbers; every sheet. Exported for tests. */
export function parseXlsx(bytes: Uint8Array, maxRows = 3000): { sheets: { name: string; rows: string[][] }[] } {
  let files: Record<string, Uint8Array>;
  try {
    files = unzipSync(bytes, { filter: (f) => f.name.startsWith("xl/") && f.name.endsWith(".xml") && f.originalSize < 40_000_000 });
  } catch {
    throw new HttpError(422, "That spreadsheet couldn't be opened.");
  }
  const shared = files["xl/sharedStrings.xml"] ? [...strFromU8(files["xl/sharedStrings.xml"]).matchAll(/<si>([\s\S]*?)<\/si>/g)].map((m) => decodeEntities([...m[1]!.matchAll(/<t[^>]*>([\s\S]*?)<\/t>/g)].map((t) => t[1]).join(""))) : [];
  const wb = files["xl/workbook.xml"] ? strFromU8(files["xl/workbook.xml"]) : "";
  const names = [...wb.matchAll(/<sheet[^>]+name="([^"]+)"/g)].map((m) => decodeEntities(m[1]!));
  const sheetFiles = Object.keys(files).filter((n) => /^xl\/worksheets\/sheet\d+\.xml$/.test(n)).sort((a, b) => Number(a.match(/\d+/)![0]) - Number(b.match(/\d+/)![0]));
  const sheets = sheetFiles.map((f, si) => {
    const xml = strFromU8(files[f]!);
    const rows: string[][] = [];
    for (const r of xml.matchAll(/<row[^>]*>([\s\S]*?)<\/row>/g)) {
      if (rows.length >= maxRows) break;
      const row: string[] = [];
      for (const c of r[1]!.matchAll(/<c ([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
        const attrs = c[1]!;
        const ref = attrs.match(/r="([A-Z]+\d+)"/)?.[1];
        const type = attrs.match(/t="(\w+)"/)?.[1];
        const inner = c[2] ?? "";
        const v = inner.match(/<v>([\s\S]*?)<\/v>/)?.[1];
        let val = "";
        if (type === "s" && v !== undefined) val = shared[Number(v)] ?? "";
        else if (type === "inlineStr") val = decodeEntities([...inner.matchAll(/<t[^>]*>([\s\S]*?)<\/t>/g)].map((t) => t[1]).join(""));
        else if (v !== undefined) val = decodeEntities(v);
        const idx = ref ? colIndex(ref) : row.length;
        while (row.length < idx) row.push("");
        row[idx] = val;
      }
      if (row.some((x) => x.trim())) rows.push(row);
    }
    return { name: names[si] ?? `Sheet${si + 1}`, rows };
  });
  return { sheets };
}

const toCsv = (rows: string[][]) => rows.map((r) => r.map((c) => (/[",\n]/.test(c) ? `"${c.replace(/"/g, '""')}"` : c)).join(",")).join("\n");

async function pdfPages(bytes: Uint8Array): Promise<string[]> {
  const { extractText, getDocumentProxy } = await import("unpdf");
  try {
    const pdf = await getDocumentProxy(bytes);
    const { text } = await extractText(pdf, { mergePages: false });
    return (Array.isArray(text) ? text : [text]).map((t) => t.replace(/[ \t]+\n/g, "\n").trim());
  } catch {
    throw new HttpError(422, "That PDF couldn't be read. If it's scanned, export it with text (OCR) first.");
  }
}

/**
 * Validates and processes an uploaded file by real content (magic bytes), not just the
 * extension. Never claims a file was read when extraction failed.
 */
export async function processUpload(name: string, bytes: Uint8Array): Promise<Processed> {
  const lower = name.toLowerCase();
  if (bytes.byteLength > MAX_FILE_BYTES) throw new HttpError(413, "Files can be up to 10 MB.");
  if (/\.(doc|xls|ppt)$/.test(lower)) throw new HttpError(415, "Legacy Office files aren't supported. Save it as .docx or .xlsx and upload again.");
  if (/\.(exe|dll|bat|cmd|msi|apk|dmg|jar|scr|com|ps1|vbs)$/.test(lower)) throw new HttpError(415, "Executable files can't be uploaded.");

  if (/\.(png|jpe?g|webp)$/.test(lower)) {
    const mime = starts(bytes, [0x89, 0x50, 0x4e, 0x47]) ? "image/png" : starts(bytes, [0xff, 0xd8, 0xff]) ? "image/jpeg"
      : starts(bytes, [0x52, 0x49, 0x46, 0x46]) && strFromU8(bytes.subarray(8, 12)) === "WEBP" ? "image/webp" : null;
    if (!mime) throw new HttpError(415, "That doesn't look like a valid PNG, JPEG or WebP image.");
    if (bytes.byteLength > MAX_IMAGE_BYTES) throw new HttpError(413, "Images can be up to 4 MB.");
    return { kind: "image", mime, imageData: b64(bytes), meta: {} };
  }
  if (lower.endsWith(".pdf")) {
    if (!starts(bytes, [0x25, 0x50, 0x44, 0x46])) throw new HttpError(415, "That file isn't a valid PDF.");
    const pages = await pdfPages(bytes);
    const text = pages.map((p, i) => `[Page ${i + 1}]\n${p}`).join("\n\n");
    if (!pages.some((p) => p.trim())) throw new HttpError(422, "No text found in this PDF. It may be a scanned image.");
    return { kind: "document", mime: "application/pdf", text: text.slice(0, MAX_TEXT), meta: { pages: pages.length } };
  }
  const isZip = starts(bytes, [0x50, 0x4b, 0x03, 0x04]);
  if (lower.endsWith(".docx")) {
    if (!isZip) throw new HttpError(415, "That file isn't a valid .docx.");
    return { kind: "document", mime: "application/vnd.openxmlformats-officedocument.wordprocessingml.document", text: docxToText(bytes).slice(0, MAX_TEXT), meta: {} };
  }
  if (lower.endsWith(".xlsx")) {
    if (!isZip) throw new HttpError(415, "That file isn't a valid .xlsx.");
    const { sheets } = parseXlsx(bytes);
    if (!sheets.length) throw new HttpError(422, "That spreadsheet has no sheets with data.");
    const text = sheets.map((s) => `### Sheet: ${s.name} (${s.rows.length} rows)\n${toCsv(s.rows)}`).join("\n\n");
    return { kind: "data", mime: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", text: text.slice(0, MAX_TEXT),
      meta: { sheets: sheets.map((s) => ({ name: s.name, rows: s.rows.length })), table: sheets[0]!.rows.slice(0, 51) } };
  }
  if (lower.endsWith(".zip")) {
    if (!isZip) throw new HttpError(415, "That file isn't a valid zip archive.");
    let files: Record<string, Uint8Array>;
    let count = 0;
    let budget = 3_000_000;
    try {
      files = unzipSync(bytes, {
        filter: (f) => {
          const ok = (CODE.test(f.name) || TEXT.test(f.name) || /\.(csv|json)$/i.test(f.name)) && !f.name.includes("..") && !/(^|\/)(node_modules|\.git|__MACOSX)\//.test(f.name)
            && f.originalSize < 400_000 && count < 40 && budget - f.originalSize > 0;
          if (ok) { count++; budget -= f.originalSize; }
          return ok;
        },
      });
    } catch {
      throw new HttpError(422, "That zip couldn't be extracted (it may be encrypted or corrupted).");
    }
    const entries = Object.entries(files);
    if (!entries.length) throw new HttpError(422, "No supported text or code files were found in the zip.");
    return { kind: "archive", mime: "application/zip", text: entries.map(([p, b]) => `### FILE: ${p}\n${strFromU8(b)}`).join("\n\n").slice(0, MAX_TEXT), meta: { files: entries.map(([p]) => p) } };
  }
  // Remaining types are text: reject binary content masquerading as text.
  const sample = bytes.subarray(0, 4096);
  if (sample.includes(0)) throw new HttpError(415, "That file looks binary, not text.");
  const raw = new TextDecoder().decode(bytes);
  if (lower.endsWith(".csv")) {
    const rows = parseCsv(raw);
    return { kind: "data", mime: "text/csv", text: raw.slice(0, MAX_TEXT), meta: { rows: rows.length, columns: rows[0]?.length ?? 0, table: rows.slice(0, 51) } };
  }
  if (lower.endsWith(".json")) {
    try {
      const v = JSON.parse(raw);
      return { kind: "data", mime: "application/json", text: JSON.stringify(v, null, 2).slice(0, MAX_TEXT), meta: { type: Array.isArray(v) ? `array of ${v.length}` : typeof v } };
    } catch (e) {
      throw new HttpError(422, `That JSON isn't valid: ${(e as Error).message.slice(0, 120)}`);
    }
  }
  if (/\.html?$/.test(lower)) return { kind: "code", mime: "text/html", text: raw.slice(0, MAX_TEXT), meta: { textPreview: htmlToText(raw).slice(0, 2000) } };
  if (CODE.test(lower)) return { kind: "code", mime: "text/plain", text: raw.slice(0, MAX_TEXT), meta: { language: lower.split(".").pop() } };
  if (TEXT.test(lower)) return { kind: "document", mime: lower.endsWith(".md") ? "text/markdown" : "text/plain", text: raw.slice(0, MAX_TEXT), meta: {} };
  throw new HttpError(415, "Unsupported file type. Try PDF, DOCX, TXT, MD, CSV, XLSX, JSON, images, code or ZIP.");
}

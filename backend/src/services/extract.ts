import { strFromU8, unzipSync } from "fflate";
import { HttpError } from "../lib/errors";

export const MAX_UPLOAD_BYTES = 8 * 1024 * 1024;
const TEXT_EXT = /\.(txt|md|markdown|csv|tsv|json|ya?ml|xml|log|rst|tex|ini|toml|sql|[cm]?[jt]sx?|py|rb|go|rs|java|kt|swift|dart|c|cc|cpp|h|hpp|cs|php|sh|css|scss|vue|svelte)$/i;

export function decodeEntities(s: string): string {
  return s.replace(/&(#x?[0-9a-f]+|amp|lt|gt|quot|apos|nbsp);/gi, (m, e: string) => {
    const k = e.toLowerCase();
    if (k === "amp") return "&";
    if (k === "lt") return "<";
    if (k === "gt") return ">";
    if (k === "quot") return '"';
    if (k === "apos") return "'";
    if (k === "nbsp") return " ";
    const n = k.startsWith("#x") ? parseInt(k.slice(2), 16) : parseInt(k.slice(1), 10);
    return Number.isFinite(n) ? String.fromCodePoint(n) : m;
  });
}

export function htmlToText(html: string): string {
  return decodeEntities(
    html
      .replace(/<(script|style|noscript|svg|nav|footer|header)[\s\S]*?<\/\1>/gi, " ")
      .replace(/<(br|\/p|\/div|\/li|\/h[1-6]|\/tr)\s*\/?>/gi, "\n")
      .replace(/<[^>]+>/g, " "),
  ).replace(/[ \t]+/g, " ").replace(/\n\s*\n\s*/g, "\n\n").trim();
}

export function docxToText(bytes: Uint8Array): string {
  let files: Record<string, Uint8Array>;
  try {
    files = unzipSync(bytes, { filter: (f) => f.name === "word/document.xml" });
  } catch {
    throw new HttpError(422, "That .docx file couldn't be opened.");
  }
  const xml = files["word/document.xml"];
  if (!xml) throw new HttpError(422, "That .docx file has no document body.");
  const s = strFromU8(xml)
    .replace(/<w:tab\/>/g, "\t")
    .replace(/<w:br[^>]*\/>/g, "\n")
    .replace(/<\/w:p>/g, "\n")
    .replace(/<[^>]+>/g, "");
  return decodeEntities(s).replace(/\n{3,}/g, "\n\n").trim();
}

async function pdfToText(bytes: Uint8Array): Promise<string> {
  const { extractText, getDocumentProxy } = await import("unpdf");
  try {
    const pdf = await getDocumentProxy(bytes);
    const { text } = await extractText(pdf, { mergePages: true });
    return (Array.isArray(text) ? text.join("\n") : text).replace(/[ \t]+\n/g, "\n").trim();
  } catch {
    throw new HttpError(422, "That PDF couldn't be read. If it's a scanned image, export it with text (OCR) first.");
  }
}

/** Turns an uploaded file into plain text. PDF, DOCX, HTML and text/code formats. */
export async function extractText(name: string, bytes: Uint8Array): Promise<string> {
  if (bytes.byteLength > MAX_UPLOAD_BYTES) throw new HttpError(413, "Files can be up to 8 MB.");
  const lower = name.toLowerCase();
  let text: string;
  if (lower.endsWith(".pdf")) text = await pdfToText(bytes);
  else if (lower.endsWith(".docx")) text = docxToText(bytes);
  else if (/\.html?$/.test(lower)) text = htmlToText(new TextDecoder().decode(bytes));
  else if (TEXT_EXT.test(lower)) text = new TextDecoder().decode(bytes);
  else throw new HttpError(415, "Supported files: PDF, DOCX, HTML, Markdown, text, CSV, JSON and source code.");
  if (!text.trim()) throw new HttpError(422, "No readable text was found in that file.");
  return text;
}

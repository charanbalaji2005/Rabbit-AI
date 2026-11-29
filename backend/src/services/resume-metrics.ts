import { keywords } from "./knowledge";

export interface Check {
  id: string;
  label: string;
  pass: boolean;
  detail: string;
}

export interface ResumeMetrics {
  wordCount: number;
  estPages: number;
  bullets: number;
  quantifiedBullets: number;
  actionVerbBullets: number;
  weakPhrases: string[];
  sections: Record<string, boolean>;
  contact: { email: boolean; phone: boolean; linkedin: boolean; github: boolean };
  keywordCoverage: number | null;
  matchedKeywords: string[];
  missingKeywords: string[];
  checks: Check[];
  /** Measured section scores, 0–10. */
  scores: { impact: number; ats: number; skills: number; clarity: number };
}

const VERBS = "achieved accelerated architected automated built championed collaborated created cut decreased delivered deployed designed developed directed drove eliminated engineered established expanded founded generated grew improved increased implemented integrated introduced launched led managed mentored migrated modernized negotiated optimized orchestrated owned pioneered reduced redesigned refactored resolved revamped saved scaled shipped simplified spearheaded streamlined trained transformed upgraded won wrote".split(" ");
const WEAK = ["responsible for", "worked on", "helped with", "assisted in", "involved in", "duties included", "tasked with", "participated in"];
const TECH = /\b(?:javascript|typescript|python|java|kotlin|swift|dart|flutter|react|next\.?js|vue|angular|node(?:\.js)?|go|golang|rust|c\+\+|c#|\.net|ruby|rails|php|laravel|sql|postgres(?:ql)?|mysql|mongodb|redis|graphql|rest|grpc|docker|kubernetes|k8s|terraform|aws|gcp|azure|cloudflare|ci\/cd|github actions|jenkins|linux|git|figma|tensorflow|pytorch|llm|machine learning|data science|spark|kafka|airflow|tableau|excel|agile|scrum|microservices|testing|jest|cypress|selenium|android|ios|firebase|supabase|tailwind|html|css|sass)\b/gi;

const clamp = (n: number, lo = 0, hi = 10) => Math.max(lo, Math.min(hi, n));
const round1 = (n: number) => Math.round(n * 10) / 10;

function jdTerms(jd: string): string[] {
  const tech = [...new Set((jd.match(TECH) ?? []).map((t) => t.toLowerCase()))];
  const freq = new Map<string, number>();
  for (const w of keywords(jd, 400)) if (w.length > 3) freq.set(w, (freq.get(w) ?? 0) + 1);
  const generic = new Set(["experience", "team", "work", "working", "role", "years", "skills", "ability", "strong", "company", "including", "using", "requirements", "preferred", "responsibilities", "candidate", "join", "looking", "knowledge", "understanding", "excellent", "build", "help", "across", "within"]);
  const frequent = [...freq.entries()].filter(([w, n]) => n >= 2 && !generic.has(w) && !tech.includes(w)).sort((a, b) => b[1] - a[1]).map(([w]) => w);
  return [...tech, ...frequent].slice(0, 30);
}

/** Deterministic, explainable measurements: the same resume always gets the same numbers. */
export function analyzeResume(text: string, jd?: string | null): ResumeMetrics {
  const lines = text.split(/\n/).map((l) => l.trim()).filter(Boolean);
  const lower = text.toLowerCase();
  const wordCount = (text.match(/\b[\w'+#.-]+\b/g) ?? []).length;
  const bulletLines = lines.filter((l) => /^(?:[•▪◦●\-–*]|\d+[.)])\s+/.test(l) || (l.length > 40 && l.length < 260 && /^[A-Z][a-z]+ed\b|^[A-Z][a-z]+ /.test(l) && VERBS.includes(l.split(/\s/)[0]!.toLowerCase())));
  const clean = (l: string) => l.replace(/^(?:[•▪◦●\-–*]|\d+[.)])\s+/, "");
  const quantified = bulletLines.filter((l) => /\d|%|\$|₹|€|£|\bx\d|\d+x\b/.test(clean(l)));
  const actionVerb = bulletLines.filter((l) => VERBS.includes(clean(l).split(/\s/)[0]!.toLowerCase().replace(/[^a-z]/g, "")));
  const weakPhrases = WEAK.filter((w) => lower.includes(w));
  const has = (re: RegExp) => re.test(lower);
  const sections = {
    experience: has(/\b(?:experience|employment|work history|professional background)\b/),
    education: has(/\b(?:education|degree|university|college|b\.?tech|bachelor|master)\b/),
    skills: has(/\b(?:skills|technologies|tech stack|tools)\b/),
    projects: has(/\b(?:projects|portfolio|open source)\b/),
    summary: has(/\b(?:summary|profile|objective|about me)\b/),
  };
  const contact = {
    email: /[\w.+-]+@[\w-]+\.[\w.]+/.test(text),
    phone: /(?:\+?\d[\d\s().-]{8,}\d)/.test(text),
    linkedin: has(/linkedin\.com\/in\//),
    github: has(/github\.com\/[\w-]+/),
  };
  let matched: string[] = [];
  let missing: string[] = [];
  let coverage: number | null = null;
  if (jd?.trim()) {
    const terms = jdTerms(jd);
    for (const t of terms) (new RegExp(`(?<![\\w])${t.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}(?![\\w])`, "i").test(text) ? matched : missing).push(t);
    coverage = terms.length ? matched.length / terms.length : null;
  }
  const b = Math.max(1, bulletLines.length);
  const qRatio = quantified.length / b;
  const vRatio = actionVerb.length / b;
  const estPages = round1(wordCount / 480);
  const avgBullet = bulletLines.length ? bulletLines.reduce((n, l) => n + clean(l).split(/\s+/).length, 0) / bulletLines.length : 0;
  const nonAscii = (text.match(/[^\x00-\x7F•▪◦●–—’“”₹€£]/g) ?? []).length / Math.max(1, text.length);

  const checks: Check[] = [
    { id: "contact", label: "Contact details", pass: contact.email && contact.phone, detail: contact.email && contact.phone ? "Email and phone found" : `Missing ${[!contact.email && "email", !contact.phone && "phone"].filter(Boolean).join(" and ")}` },
    { id: "sections", label: "Standard sections", pass: sections.experience && sections.education && sections.skills, detail: `Found: ${Object.entries(sections).filter(([, v]) => v).map(([k]) => k).join(", ") || "none"}` },
    { id: "length", label: "Length", pass: wordCount >= 250 && wordCount <= 1100, detail: `${wordCount} words (~${estPages} pages)` },
    { id: "quantified", label: "Quantified results", pass: qRatio >= 0.35, detail: `${quantified.length} of ${bulletLines.length} bullets include numbers` },
    { id: "verbs", label: "Strong action verbs", pass: vRatio >= 0.5, detail: `${actionVerb.length} of ${bulletLines.length} bullets start with an action verb` },
    { id: "weak", label: "No filler phrases", pass: weakPhrases.length === 0, detail: weakPhrases.length ? `Found “${weakPhrases.join("”, “")}”` : "None found" },
    { id: "bullets", label: "Concise bullets", pass: avgBullet > 0 && avgBullet <= 32, detail: bulletLines.length ? `Average ${Math.round(avgBullet)} words per bullet` : "No bullet points detected" },
    { id: "parse", label: "ATS-readable text", pass: nonAscii < 0.02 && wordCount > 150, detail: nonAscii < 0.02 ? "Text extracts cleanly" : "Unusual characters suggest icons, columns or images" },
    { id: "links", label: "Profile links", pass: contact.linkedin || contact.github, detail: [contact.linkedin && "LinkedIn", contact.github && "GitHub"].filter(Boolean).join(" and ") || "No LinkedIn or GitHub link" },
  ];
  if (coverage !== null) checks.push({ id: "keywords", label: "Job keywords", pass: coverage >= 0.6, detail: `${matched.length} of ${matched.length + missing.length} key terms from the job description` });

  const passRate = (ids: string[]) => ids.filter((id) => checks.find((c) => c.id === id)?.pass).length / ids.length;
  const scores = {
    impact: round1(clamp(qRatio * 11 + vRatio * 4 - weakPhrases.length * 0.8)),
    ats: round1(clamp(10 * passRate(["contact", "sections", "length", "parse", "links"]))),
    skills: round1(coverage !== null ? clamp(coverage * 11) : clamp((sections.skills ? 5 : 2) + Math.min(5, (text.match(TECH) ?? []).length * 0.4))),
    clarity: round1(clamp(10 * passRate(["bullets", "weak", "verbs"]) * 0.7 + (wordCount <= 1100 ? 3 : 1))),
  };
  return {
    wordCount, estPages, bullets: bulletLines.length, quantifiedBullets: quantified.length, actionVerbBullets: actionVerb.length,
    weakPhrases, sections, contact, keywordCoverage: coverage === null ? null : round1(coverage * 100), matchedKeywords: matched, missingKeywords: missing, checks, scores,
  };
}

const norm = (s: string) => s.toLowerCase().replace(/[^a-z0-9%$+#]+/g, " ").trim();

/** True when the quote really appears in the resume (exact, or ≥ 80% of its words in order nearby). */
export function quoteFound(resume: string, quote: string): boolean {
  const q = norm(quote);
  if (q.length < 6) return false;
  const r = norm(resume);
  if (r.includes(q)) return true;
  const words = q.split(" ").filter((w) => w.length > 2);
  if (words.length < 3) return false;
  const rw = r.split(" ");
  const first = words[0]!;
  for (let i = 0; i < rw.length; i++) {
    if (rw[i] !== first) continue;
    const window = rw.slice(i, i + words.length * 2).join(" ");
    if (words.filter((w) => window.includes(w)).length / words.length >= 0.8) return true;
  }
  return false;
}

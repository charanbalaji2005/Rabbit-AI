# Rabbit AI

Self-learning AI agents powered by your own API keys. Users connect their AI providers, build agents, teach them with knowledge and feedback, fine-tune them, and call them from their own apps through an OpenAI-compatible API.

```
app/                Flutter app (Android, iOS, desktop, web)
app/native/         llama.cpp pin + on-device engine tests
model-compression/  compressed (GGUF) model catalog, bundling and quantization scripts
backend/            Cloudflare Worker: Hono + Better Auth + Drizzle + Neon PostgreSQL (+ pgvector)
cli/                `rabbit` CLI (Node 18+, zero dependencies)
docs/OFFLINE_AI.md  how the on-device model works and how to build the APK with it
```

## What's new in v6: offline AI built into the APK

- **A compressed model ships inside the APK** (default: Qwen2.5 1.5B Instruct, Q4_K_M, ~1.1 GB, about 3.3× smaller than F16). Users get it on install, with no download afterwards. Build with `python3 model-compression/bundle_models.py [--edition lite|standard|plus|pro|all]`, then `flutter build apk --release --target-platform android-arm64`.
- **Runs on the phone:** llama.cpp (C++/JNI) inside the app, on the CPU, with the fastest ARM kernels the phone supports (dotprod / i8mm / SVE). Weights are memory-mapped and the KV cache is Q8_0. Prompts are cached across turns. Thread count and context size depend on RAM, cores, battery and heat.
- **Chat works without a network:** on-device is the default model, `/offline` works with no account, signed-in users stay signed in offline, and a cloud request that can't reach the server is answered on the phone instead.
- Full details, editions, Play Store asset packs, licenses and what's been tested: [docs/OFFLINE_AI.md](docs/OFFLINE_AI.md).

## What's new in v5

- **GitHub repo search in chat**: ask for repositories ("best Flutter state management repos", "top 8 Python scraping tools") and the router sends it to the official GitHub search API (no model call needed). Results: **5 by default, up to 10** if you ask for more, sorted by stars, archived repos excluded, language detected ("in Python" → `language:Python`). If a search is too narrow it widens once (OR of key terms) to reach 5. Repo cards show avatar, name, description, stars, language, last update and license, with open and copy-link actions; the model writes the summary using only those real links. Uses your GitHub token when connected (higher rate limits).
- **Connect Claude** (`/connect/claude`, also from Provider keys, the model picker and the profile menu): a guided 4-step flow: open the Anthropic Console → create a key → paste and verify (saved encrypted, tested against Anthropic) → pick a Claude model and start chatting. Anthropic doesn't allow third-party apps to sign in with Claude.ai Pro/Max subscriptions or reuse Claude Code's login, so Claude in Rabbit AI uses the Anthropic API with the user's key (billed in the Anthropic Console).
- **Personal AI memory in Neon** (`user_memories`, pgvector): Rabbit AI remembers lasting facts and preferences across all chats, not just agents. "Remember that…" saves instantly; automatic learning uses a free 8B model (never your keys or free messages); relevant memories are recalled per message by semantic search. Memory page: toggle memory and auto-learning, add, edit, pin, disable, delete or clear everything. Incognito chats never read or write memory. Agents keep their own separate memory.
- **Liquid Glass slab + Mist background**: glass now has a polished rim, inner bevel, edge glow, a bright bottom light line, a top sheen and a deeper soft shadow (like a real frosted slab). New Settings → Workspace → Background: **White** (default) or **Mist** (cool grey gradient). On white, a faint hairline keeps glass edges visible.
- **More animations**: 3D tilt with glare on cards (`TiltOnHover`), a rotating gradient glow around the composer while focused or generating (`GlowBorder`), streamed text that fades in from the bottom (`StreamingReveal`), confetti celebrations after connecting Claude, creating an agent or applying a tune (`celebrate`), and animated step progress in Connect Claude.

## What's new in v4

- **Brand**: the smiling rabbit is the app mark everywhere (`RabbitMark`, logo, launcher icons). Regenerate every icon from `app/` with `python branding/generate_icons.py` (store and Google consent-screen logos land in `app/branding/`). Palette: Space Obsidian `#121214`, Rabbit Indigo `#6366F1`, Aurora Purple `#A855F7`, Teal Mint `#2DD4BF`, Free Emerald `#10B981`, Warm Off-White `#F9F9F8`.
- **New Get Started** following the design (the character stands free, larger, with 3D pointer tilt, float, ground shadow, halo, orbiting dots and sparkles; no tile): glass icon tile with halo, kicker, black headline + gradient line, model pills (free ones with an emerald dot), feature rows, dots + Continue.
- **Files in chat**: up to 10 per message, 10 MB each, with upload progress, cancel, retry and remove. Processed on the server by content (magic bytes): PDF (page-tagged for citations), DOCX, TXT/MD, CSV, XLSX (all sheets), JSON (validated), code, ZIP (limits, path checks, no binaries) and PNG/JPEG/WebP (sent to vision models: Gemini, Llama 4 on Groq, GPT-4.1, Claude). Legacy .doc/.xls and executables are refused with a clear message. Files are untrusted context (prompt-injection guarded) and follow-up questions keep seeing earlier files in the chat. Tap a file to preview text, tables or images.
- **Structured replies**: the model may emit validated ```` ```nexora-card ```` JSON blocks (summary, info, note, warning, success, error, steps, checklist, takeaways, recommendation, stats, comparison, table), rendered as animated glass cards with copy and collapse. Invalid blocks fall back to visible code; plain answers stay plain.
- **Email drafts**: ```` ```nexora-email ```` → an "Email Draft Ready" card at the top of the reply: Open in Email App (RFC 6068 `mailto:` with percent-encoding and CRLF), Copy email/subject/body, Edit draft, plus Gmail/Outlook web fallbacks. Addresses are validated; invented ones are dropped. Nothing is ever sent automatically.
- **Locked chats**: lock any chat (PIN, 4–8 digits; optional fingerprint/Face ID via `local_auth`). Enforced on the server: locked chats are hidden from lists and search, and their messages and files need a 15-minute HMAC unlock token. 5 wrong PINs lock for 15 minutes. Locking removes any share link.
- **Incognito chats**: nothing is stored (no conversation, messages or memories), the agent doesn't learn, and share is refused; the client keeps the history for context.
- **Timestamps** on every message, with Today / Yesterday separators.
- **Free models on Groq + Gemini**: set `GEMINI_API_KEY` as well as `GROQ_API_KEY`; both model lists are fetched live and share the daily allowance.
- **Self-retraining**: an hourly cron (`[triggers] crons`) re-tunes agents with ≥ 5 new approved examples and applies the result only if it scores ≥ 0.5 higher on held-out examples, reaches 6/10 and no case drops by more than 2. Every decision is logged in Learning history; toggle per agent in Tune.
- **More liquid**: buttons get a liquid splash from the touch point and a hover sheen; icons spring and tilt (`LiquidIcon`, `LiquidIconButton`); a new gradient **send orb** with an always-visible arrow and a spinning stop state (fixes the invisible dark-mode send icon).
- **New-chat cinematic** (`CinematicStage`, ~1.8 s): on the first message of each new conversation, light and particles converge into a glowing core, release in a soft bloom and three staggered shockwave rings, aurora ribbons and turning light rays sweep the background, then particles bloom outward with trails and sparkles twinkle; the chat content dips and un-blurs as the wave passes, with a haptic tap at the release. State lives with that conversation's screen, so it never replays for later messages, reopened chats or reloads, and it plays again for the next new chat. Respects Reduce Motion.

## What's new in v3

- **Liquid Glass UI (iOS 26 style)** everywhere: `LiquidGlass` = backdrop blur + 1.8× saturation, a 7–30% white tint, a specular rim whose highlight follows the pointer, an inner meniscus band and a moving glint; `LiquidPressable` jelly press (spring physics); a slowly drifting colour field (`AmbientBackground`) behind every screen so the glass refracts something. Settings → Workspace → **Clear / Tinted / Reduce transparency**, like iOS.
- **Motion on everything**: staggered reveal (fade + rise + un-blur) for lists, menus, messages and cards; liquid page transitions; spring dialogs over a blurred backdrop (`showLiquidDialog`); shimmer skeletons for every loading state; animated counters, score rings and bars; iOS-style `LiquidSwitch`; animated sun/moon **theme toggle** (top bar and Get Started) with a 520 ms theme cross-fade; Hero-animated agent avatars; rotating composer hints.
- **AI-decided tools, no buttons**: `services/tools.ts` routes each message. Free regex rules catch obvious cases (zero tokens); only ambiguous ones cost one tiny call (~100 tokens in, ≤70 out) to a free 8B model (Workers AI, else Groq), which also rewrites follow-ups into standalone queries for better retrieval. Tools: **web search** (DuckDuckGo), **regenerate** ("try again but shorter"), **share** ("share this chat" → public read-only Liquid Glass page at `/s/:token`) and **unshare** ("stop sharing").
- **Search results like a search engine**: favicons, domains, titles, snippets, with "the agent decided to search", reranked by a free cross-encoder; only the top two pages are read and compressed.
- **Leaner RAG**: hybrid candidates → `bge-reranker-base` rerank → near-duplicate removal → extractive compression to ~800 tokens of the most relevant sentences.
- **Fine-tune studio** (agent → Tune): draft training examples with AI (grounded in knowledge), import JSONL/CSV (OpenAI chat format too), **Instant tune (free)**, which optimises instructions and proves it on held-out examples with before/after judge scores (apply or revert), and **weight fine-tunes** on OpenAI or Together AI (LoRA) with your key.
- **Genuine resume rating**: deterministic metrics (quantified bullets, action verbs, filler phrases, sections, contact, length, ATS readability, job-keyword coverage) blended 50/50 with the model's judgment; every AI claim must quote the resume and is verified against the text. Invented evidence is discarded and unverifiable section scores are capped at 6/10. Temperature 0.

## What's new in v2

- **Glass + depth UI** – frosted panels with gradient rims (`GlassPanel`) and tactile buttons with layered shadows, top highlight and press-down (`DepthButton`, `DepthCircle`) used across the app.
- **Free tier on Groq** – every chat model Groq currently serves, fetched live from Groq's `/models` (cached 1 h), with a per-user daily allowance (`FREE_DAILY_MESSAGES`, default 50) counted atomically in Postgres.
- **Advanced RAG** – PDF (unpdf) / DOCX / HTML / code extraction → chunking → Workers AI embeddings (`bge-base-en-v1.5`, 768-d) → pgvector HNSW + Postgres full-text, fused with Reciprocal Rank Fusion, neighbour-chunk expansion, and untrusted-content wrapping against prompt injection. Answers cite sources.
- **DuckDuckGo web search** – Instant Answer API + lite results page, top pages fetched and trimmed to their most relevant passage, cited as `[W1]`. Per agent: off / automatic (time-sensitive questions) / always; per message toggle in the composer.
- **Learning engine v2** – learning modes (adaptive / ask first / manual), suggestions you approve or reject, "why I learned this" reasons with confidence, pinning, semantic memory retrieval, deduplication, explicit "remember…/always…/never…" teaching, clear learned memories, and a learning timeline.
- **API key customization** – scopes (chat, knowledge:write, resume:grade), requests per minute, daily cap, max tokens, fixed temperature, caller system-prompt policy, web search, allowed browser origins, expiry. Editable after creation.
- **More 3D avatars** – Sphere, Cube, Blob and Saturn, all with the same moods and colour themes.
- **GitHub** – connect a fine-grained token, browse repos, import a repo (README/docs/source ranked and size-limited) into an agent's knowledge; GitHub profiles enrich resume grades.
- **Resume grader** – structured rubric (overall, sections, strengths, improvements, ATS keywords, GitHub insights) validated with zod; correcting a grade trains a grader agent (approved example + grading lesson) so it calibrates to your bar.
- **`rabbit` CLI** – account sign-in (Google, GitHub, email, sign-up), model/agent pickers, chat history, animated UI, chat, ask, `knowledge push` (respects .gitignore), `github import` via `gh auth token`, `resume grade`.
- **New Get Started** – three pages, one main feature each.

## Status

| Part | State |
|---|---|
| Backend | Type-checks, 21 unit tests pass, Worker bundles with Wrangler |
| Flutter app | Complete source, **not yet compiled** (no Flutter SDK was available while writing it). Run `flutter analyze` first and expect a few small fixes. |

## How the learning works

Each reply is built from the agent's instructions plus only the material relevant to the latest message:

1. **Memories** – facts, preferences, "always do" instructions and lessons. Instructions and the 3 newest lessons are always included; facts and preferences are ranked by keyword overlap (top 6).
2. **Knowledge** – uploaded text is split into ~1,200-character passages and searched with Postgres full-text search (top 4). No embedding costs.
3. **Approved examples** – up to 3 matching examples guide style.

The agent improves through:

- **👍** saves the question and answer as an approved example.
- **👎 + note** asks the agent's own model to distill the correction into a one-line lesson, stored as a memory.
- **Every 4th message** (if memory is on) it extracts at most 3 durable facts or preferences the user stated, skipping sensitive categories.
- **Fine-tuning** – at 10+ approved examples, upload them to OpenAI with the user's key, start a job, poll status, then switch the agent to the fine-tuned model.

Users can view, edit, toggle and delete every memory and example in the agent's **Learning** tab.

## Agent API ("use your agent in your own app")

In an agent's **API** tab, create a key (`nx_live_…`, shown once, stored as a SHA-256 hash). Then:

```js
import OpenAI from "openai";
const client = new OpenAI({ baseURL: "https://<worker>/api/v1", apiKey: process.env.RABBIT_API_KEY });
const res = await client.chat.completions.create({ model: "<agent id>", messages: [{ role: "user", content: "Hi" }] });
```

`stream: true` returns OpenAI-format SSE chunks. Requests use the agent's instructions, memories, knowledge and examples, and are billed to the owner's provider key. API traffic does not create new memories.

---

## Setup

### 1. Neon database

1. Create a project at neon.tech and copy the **pooled** connection string (host contains `-pooler`).
2. Apply the schema:
   ```bash
   cd backend
   npm install
   DATABASE_URL="postgresql://…-pooler…/neondb?sslmode=require" npm run db:migrate
   ```
   The SQL is in `backend/migrations/0000_init.sql` if you prefer to paste it into the Neon SQL editor.

### 2. Google OAuth

In Google Cloud Console → APIs & Services → Credentials:

1. Configure the OAuth consent screen.
2. Create a **Web application** client. Its ID and secret go to the backend (`GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`). The same Web client ID is the Flutter `GOOGLE_SERVER_CLIENT_ID`; this makes the ID token's audience match what the backend verifies.
3. Create an **Android** client with your package name and SHA-1 (`cd app/android && ./gradlew signingReport`).
   Add `<BETTER_AUTH_URL>/api/auth/callback/google` (e.g. `https://rabbit-ai-api.onrender.com/api/auth/callback/google`) to this client's **Authorized redirect URIs**; the CLI's browser sign-in uses it.
4. Create an **iOS** client with your bundle ID. Its ID is `GOOGLE_IOS_CLIENT_ID`; add its reversed form (`com.googleusercontent.apps.…`) as a URL scheme in `ios/Runner/Info.plist`.

### 3. Cloudflare Worker

```bash
cd backend
npx wrangler login
npx wrangler secret put DATABASE_URL
npx wrangler secret put BETTER_AUTH_SECRET      # openssl rand -base64 32
npx wrangler secret put KEY_ENCRYPTION_SECRET   # openssl rand -base64 32  (exactly 32 bytes; never change it or stored keys become unreadable)
npx wrangler secret put GOOGLE_CLIENT_ID
npx wrangler secret put GOOGLE_CLIENT_SECRET
npx wrangler secret put RESEND_API_KEY          # optional, for password-reset emails
```

Edit `[vars]` in `wrangler.toml` (`BETTER_AUTH_URL` = your Worker URL, `ALLOWED_ORIGINS` for Flutter web, `EMAIL_FROM`), then:

```bash
npm run deploy
npx wrangler tail     # live logs
```

Optional bindings in `wrangler.toml`: `[ai]` enables free **Rabbit Open Models** (Workers AI); `[[ratelimits]]` enables per-user and per-key rate limiting (60/min). Remove either block if unused.

Local development: copy `.dev.vars.example` to `.dev.vars`, fill it in, run `npm run dev`. With `APP_ENV=development` and no Resend key, reset emails are printed to the console.

### 3b. Free tier (optional)

Also `npx wrangler secret put GEMINI_API_KEY` (Google AI Studio key) for free Gemini models and image understanding.


Create a key at console.groq.com and set it as a secret: `npx wrangler secret put GROQ_API_KEY`. Tune `FREE_DAILY_MESSAGES` in `wrangler.toml`. Groq applies its own rate limits to that key across all your users, so keep the daily allowance modest or upgrade your Groq plan.

### 3c. Migrations

`0002_tools_tuning_share.sql` adds share links and tuning runs.

### 3c-bis. Migrations for v2

`npm run db:migrate` applies `0001_rag_learning_free_tier.sql`, which runs `CREATE EXTENSION IF NOT EXISTS vector` (Neon supports pgvector) and adds the new tables and columns. Existing knowledge has no embeddings; re-upload sources to make them semantically searchable (keyword search keeps working meanwhile).

### 3d. CLI

```bash
cd cli && npm i -g .
rabbit              # sign in (Google, GitHub, email + password, or create an account), then chat
rabbit models       # pick a default model ↑↓   ·   rabbit agents · rabbit history · rabbit whoami
rabbit logout
rabbit key          # optional: agent API key for knowledge push / github import / resume grade
```

Google and GitHub sign-in open the website's OAuth flow in your browser and hand a one-time code back to the CLI on `http://127.0.0.1:<random port>/callback`; the CLI redeems it with a PKCE verifier (`/auth/mobile/*` on the backend). `rabbit server <url>` points the CLI at another backend (default `https://rabbit-ai-api.onrender.com`). `rabbit effects off` or `NO_COLOR=1` turns off animations and colour.

### 4. Flutter app

Requires Flutter 3.32 or newer.

```bash
cd app
flutter create . --org com.yourcompany --project-name nexora_ai --platforms android,ios,web,macos,windows,linux
flutter pub get
flutter analyze
flutter test
flutter run \
  --dart-define=API_BASE_URL=https://nexora-api.<you>.workers.dev \
  --dart-define=GOOGLE_SERVER_CLIENT_ID=<web-client-id>.apps.googleusercontent.com \
  --dart-define=GOOGLE_IOS_CLIENT_ID=<ios-client-id>.apps.googleusercontent.com
```

`flutter create .` generates the platform folders without touching `lib/`. Then add platform permissions:

**Biometric chat unlock (local_auth)**: on Android make `MainActivity` extend `FlutterFragmentActivity` and add `<uses-permission android:name="android.permission.USE_BIOMETRIC"/>`; on iOS add `NSFaceIDUsageDescription` to Info.plist.

**Android** – `android/app/src/main/AndroidManifest.xml`:
```xml
<uses-permission android:name="android.permission.INTERNET"/>
<uses-permission android:name="android.permission.RECORD_AUDIO"/>
<queries><intent><action android:name="android.speech.RecognitionService"/></intent></queries>
```
Set `minSdkVersion 23` in `android/app/build.gradle` (required by flutter_secure_storage).

**iOS** – `ios/Runner/Info.plist`:
```xml
<key>NSMicrophoneUsageDescription</key><string>Rabbit AI uses the microphone for voice input.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Rabbit AI turns your speech into text.</string>
```
plus the Google reversed-client-ID URL scheme.

For the Android emulator against a local Worker use `API_BASE_URL=http://10.0.2.2:8787`.

Release build: `flutter build appbundle --dart-define=…` / `flutter build ipa --dart-define=…`.

---

## Security model

- Session tokens live in the platform keychain/keystore (flutter_secure_storage); the app never holds database credentials or server secrets.
- Provider keys are AES-256-GCM encrypted with `KEY_ENCRYPTION_SECRET`, with the user ID and provider as additional authenticated data, so a ciphertext can't be decrypted under another account. They're decrypted only in memory per request and never returned to clients, logged or put in errors.
- Server-side keys are required so the agent API works when your phone is off. The trade-off: whoever holds `KEY_ENCRYPTION_SECRET` plus database access can decrypt keys. Keep the secret in Cloudflare secrets only.
- Every `/v1` route checks the Better Auth session and ownership server-side; client-supplied user IDs are never trusted.
- Custom endpoints must be HTTPS and are blocked from localhost, private, link-local and metadata addresses. Hostname checks can't fully stop DNS rebinding; Workers can't reach your private network anyway.
- Zod validation on every input, 1 MB body limit, provider timeouts (90 s), generic error responses, secure headers, CORS allow-list.

## Known limitations

- **Files**: scanned PDFs need OCR first; legacy .doc/.xls aren't supported; images aren't sent to text-only models (Workers AI open models). Drag-and-drop and paste of files aren't implemented yet (use the attach button). Uploaded bytes for documents aren't kept, only extracted text; images are stored (≤ 4 MB) so chats can be reopened.
- **Self-retraining** runs on Cloudflare Cron; each run costs ~10 model calls on the agent's provider (3 free-tier messages on free models).
- **Card blocks** depend on the model following the format; weaker models may skip cards (answers still render as Markdown).

- **Liquid Glass cost:** many live blurs over an animated background are GPU-heavy on low-end phones. The app respects Reduce Motion (stops the background) and offers Reduce Transparency (no blur). True lens refraction (shader displacement) isn't included; the look is built from blur, saturation and light.
- **Instant tune** uses ~10 model calls per run (counts as 3 free-tier messages) and needs ≥ 4 approved examples. Scores come from an LLM judge on a small held-out set, so treat them as a signal, not a benchmark.
- **Together AI fine-tuning:** verify the base model is fine-tunable in their current catalog; the job API shapes may change.

- **DuckDuckGo** has no official full-results API. The lite HTML endpoint is best effort and may rate-limit or block Cloudflare IPs; the Instant Answer API still works, and the UI says when results are thin. For guaranteed results, swap in a paid search API behind `services/websearch.ts`.
- **Workers Free subrequest limit (50/request):** GitHub imports default to 25 files (`GITHUB_IMPORT_MAX_FILES`). Raise it on Workers Paid (1,000 subrequests). The CLI has no such limit.
- **Embeddings** use Workers AI's free daily allocation; heavy ingestion may need the paid tier. Without the `AI` binding, retrieval falls back to keyword search.
- Scanned (image-only) PDFs have no text layer; OCR is not included.
- The resume grader is decision support. Check local rules on automated processing of candidates' data.

- **Workers free plan CPU limit:** Better Auth's scrypt password hashing can exceed the 10 ms CPU budget. Use Workers Paid (or Google sign-in only) in production.
- **Flutter web streaming:** `package:http` buffers responses in browsers, so replies appear all at once on web. Swap in `fetch_client` for live streaming there. Mobile and desktop stream live.
- **Google sign-in on web** needs the newer `google_sign_in` web button flow; this build targets mobile.
- Knowledge upload accepts text formats only (TXT, MD, CSV, JSON, HTML, XML, YAML). PDF/DOCX extraction is not implemented.
- Avatars are stored inline (≤140 KB). Move to Cloudflare R2 for larger files.
- Model IDs in `backend/src/providers/index.ts` are suggestions and change over time; users can type any ID or load the live list from their provider.
- Fine-tuning is implemented for OpenAI only.
- Legal pages contain bracketed placeholders (`[Your company legal name…]`, contact email, governing law). Fill them in and have counsel review before launch.

## Tests

```bash
cd backend && npm test && npm run typecheck
cd app && flutter test
```

Backend tests cover the key vault (round-trip, cross-user rejection, secret length), SSRF validation, chunking, keyword ranking, prompt assembly and the SSE parser. Flutter tests cover validators, every dot-face mood, the auth mode toggle and login validation.

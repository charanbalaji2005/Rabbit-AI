# Rabbit AI CLI

```
  (\(\      ██████╗  █████╗ ██████╗ ██████╗ ██╗████████╗
  ( ^.^)    ██╔══██╗██╔══██╗██╔══██╗██╔══██╗██║╚══██╔══╝
  o_(")(")  ██████╔╝███████║██████╔╝██████╔╝██║   ██║
```

Your Rabbit AI agents in the terminal. Sign in with your Rabbit AI account, pick a model or agent, and chat — with streaming Markdown, history and incognito mode. Groq is the default AI, free on the Rabbit AI server.

Requires Node.js 18 or newer. No dependencies.

## Install

```bash
npm install -g rabbit-ai-cli
rabbit
```

## Sign in

`rabbit login` offers:

- **Sign in with your browser** (recommended): opens the Rabbit AI sign-in page — email and password, create an account, Google or GitHub.
- **Continue with Google / GitHub**: straight to the provider in your browser.
- **Email and password** or **Create a new account**, right in the terminal (with the 6-digit code from your inbox).

Browser sign-in hands a one-time code back to the CLI on `127.0.0.1`, redeemed with a PKCE verifier, so your session token never appears in a URL. The session is stored in `~/.rabbit-ai/config.json` (readable only by you). `rabbit logout` signs out.

## Commands

| Command | What it does |
| --- | --- |
| `rabbit` | Start chatting (signs you in first if needed) |
| `rabbit chat [--incognito]` | Interactive chat |
| `rabbit ask "question"` | One-off answer; pipes work: `cat notes.md \| rabbit ask "summarise"` |
| `rabbit models` | Pick your default model (↑↓, Enter) |
| `rabbit agents` | Pick your default agent |
| `rabbit history` | Continue a saved chat |
| `rabbit whoami` | Account, usage and defaults |
| `rabbit logout` | Sign out |
| `rabbit effects on\|off` | Animations, gradients and spinners |
| `rabbit server [url]` | Show or change the server |
| `rabbit status` | Check the server is up |

Inside a chat: `/model`, `/agent`, `/new`, `/history`, `/incognito`, `/web on|off|auto`, `/file <path>`, `/effects`, `/clear`, `/whoami`, `/logout`, `/exit`. Ctrl+C stops a reply.

### Agent API key tools

These use an agent API key (`nx_live_…`, from the agent's API tab in the app). Save it with `rabbit key`.

```bash
rabbit knowledge push [dir]          # teach the agent from a git repo (respects .gitignore)
rabbit knowledge add <file>          # PDF, DOCX or text
rabbit github import <owner/repo>    # uses `gh auth token` or GITHUB_TOKEN for private repos
rabbit resume grade <file> [--job jd.txt] [--github user] [--json]
```

## Environment

| Variable | Purpose |
| --- | --- |
| `RABBIT_SERVER` | Server URL (default `https://rabbit-ai-api.onrender.com`) |
| `RABBIT_TOKEN` | Session token, for CI |
| `RABBIT_API_KEY` | Agent API key |
| `NO_COLOR` | Plain output, no animations |

## License

AGPL-3.0 — see [LICENSE](LICENSE).

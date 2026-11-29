# Rabbit AI Admin

The separate admin panel for Rabbit AI. It's a Flutter app that runs on the web, Windows, macOS, Linux, Android and iOS,
and talks only to the backend's `/admin/api` (see [backend/ADMIN_API.md](../backend/ADMIN_API.md)).

## Run

```bash
cd admin
flutter pub get
flutter run -d chrome --web-port 5174 --dart-define=API_BASE_URL=http://localhost:8787
# or against production:
flutter run -d chrome --web-port 5174 --dart-define=API_BASE_URL=https://rabbit-ai-api.onrender.com
```

To build a web release, run `flutter build web --release --dart-define=API_BASE_URL=https://your-api`. Host `build/web` on
its own origin (for example `admin.your-domain.com`). The page is marked `noindex`.

## Backend settings

Set these on the API server. Secrets go in `.env` / `.dev.vars` or the host's secret store, never in git.

| Variable | Purpose |
|---|---|
| `ADMIN_ENABLED=true` | Turns the admin API on. Without it, every `/admin/api` route returns 404. |
| `ADMIN_OWNER_EMAILS` | Comma-separated emails that become `owner` the first time they sign in to the panel. |
| `ADMIN_ORIGINS` | Comma-separated browser origins allowed to call the admin API, e.g. `http://localhost:5000,https://admin.your-domain.com`. |
| `ADMIN_IP_ALLOWLIST` | Optional comma-separated IPs. When set, the admin API only answers requests from them. |

## First sign-in (one time)

1. On the server, in `backend/`, run:
   ```bash
   npm run admin:setup -- you@example.com
   ```
   This prints a single-use setup code (`XXXX-XXXX-XXXX-XXXX`) that is valid for 30 minutes. The account must already
   exist in Rabbit AI.
2. Open the admin app and choose **Set up admin access**. Enter your email, the setup code and a new **admin password**.
   It needs at least 12 characters and must not contain your email. It is separate from your app login, which may be
   Google-only.
3. Scan the QR code with an authenticator app (Google Authenticator, 1Password, Authy…) and enter the 6-digit code.
4. Save the recovery codes it shows. They appear only once, and each one works once if you lose your authenticator.

After that, sign in with email + admin password + authenticator code. An owner can also issue a setup code for another
admin from **Users → user → Issue admin setup code**.

## Security model (client side)

- **Memory-only token.** The admin session token is never written to disk, local storage or cookies, so reloading or
  closing the app signs you out.
- **Idle sign-out.** After 15 minutes without any pointer or keyboard input you are signed out. A warning appears one
  minute before. The server also expires sessions after 30 minutes idle or 12 hours in total.
- **Step-up.** Sensitive actions (deletes, role changes, settings, SQL console, maintenance) need a fresh authenticator
  code. The app prompts for it and retries the action automatically. Elevation lasts 10 minutes.
- **401 handling.** Any rejected session clears the token and returns you to the sign-in screen.
- **No secrets on screen.** Provider keys show only their last characters, API keys only their prefix, message text is
  never shown, and secret database columns are redacted by the server.
- Every destructive action asks for confirmation, and account or agent deletion requires typing the name or email.

## Screens

Dashboard · Users (search, filter, ban/unban, revoke sessions, reset free usage, verify email, toggle provider keys,
roles, delete, admin setup codes) · Agents · API keys · Conversations (metadata only) · Fine-tune jobs · Usage
(7/30/90 days) · Database (overview, table sizes, table browser, read-only SQL console, maintenance) · Settings
(maintenance mode, registration, free tier) · Audit log · Security (your admin sessions, step-up status) · System.

## Tests

```bash
flutter analyze
flutter test
```

The tests cover API error parsing, bearer headers, the elevation retry, 401 handling, the admin password rules, the
login/setup screens, and a smoke test that renders every screen with sample data at desktop and phone sizes.

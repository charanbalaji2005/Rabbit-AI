# Deploying Rabbit AI to Render

The backend runs on Render as a Node web service, with its database on Neon. The Flutter app talks to it at `https://rabbit-ai-api.onrender.com`.

## Names to use

| What | Name |
|---|---|
| App name (everywhere users see it) | **Rabbit AI** |
| GitHub repo for this backend | `rabbit-ai-backend` |
| GitHub repo for the Flutter app | `Rabbit-AI` (already exists) |
| Render Blueprint | `rabbit-ai` |
| Render web service | `rabbit-ai-api` → `https://rabbit-ai-api.onrender.com` |
| Render region | Ohio (same region as the Neon database) |
| Android package (applicationId) | `com.rabbitai.app` |
| Google OAuth consent screen app name | **Rabbit AI** |
| Google OAuth client: web (already created) | `Rabbit AI Web` |
| Google OAuth client: Android (create it) | `Rabbit AI Android` |
| Logos | `app/branding/rabbit-ai-logo-512.png` (Play Store), `app/branding/rabbit-ai-logo-120.png` (Google consent screen) |

## 1. Push the backend to GitHub

Create an empty **private** repo called `rabbit-ai-backend` on GitHub, then from this `backend/` folder run:

```bash
git init
git add .
git status            # check that .env and .dev.vars are NOT listed
git commit -m "Rabbit AI backend"
git branch -M main
git remote add origin https://github.com/<your-username>/rabbit-ai-backend.git
git push -u origin main
```

`.env` and `.dev.vars` hold your secrets and are excluded by `.gitignore`. Never commit them.

## 2. Create the service on Render

1. Sign in at [dashboard.render.com](https://dashboard.render.com) with GitHub.
2. Click **New → Blueprint**, pick `rabbit-ai-backend`, and name the Blueprint `rabbit-ai`.
3. Render reads `render.yaml` and asks for the secret values. Copy each one from your local `backend/.env`:

| Variable | Value |
|---|---|
| `DATABASE_URL` | from `backend/.env` (Neon pooled connection string) |
| `KEY_ENCRYPTION_SECRET` | from `backend/.env`. **Never change it later**, or saved user API keys can't be decrypted. |
| `GOOGLE_CLIENT_ID` | from `backend/.env` |
| `GOOGLE_CLIENT_SECRET` | from `backend/.env` |
| `GROQ_API_KEY` | optional: enables free chat for all users ([console.groq.com](https://console.groq.com)) |
| `GEMINI_API_KEY` | optional: free Gemini models and image understanding ([aistudio.google.com](https://aistudio.google.com)) |
| `RESEND_API_KEY` | optional: password-reset emails ([resend.com](https://resend.com)) |

Render generates `BETTER_AUTH_SECRET` itself. `APP_ENV`, `ALLOWED_ORIGINS` and the free-tier limits are already set in `render.yaml`.

4. Click **Apply**. Each deploy runs `npm ci`, then the database migrations, then `npm start`.
5. When the deploy is live, open `https://rabbit-ai-api.onrender.com/health`. You should see `{"ok":true,...}`.

If Render says the name is taken, it gives you a URL like `rabbit-ai-api-abcd.onrender.com`. Use that URL in steps 3 and 4 instead.

## 3. Configure Google sign-in

In [Google Cloud Console](https://console.cloud.google.com), open the project that owns your client ID.

1. **OAuth consent screen** (Google Auth Platform → Branding):
   - App name: **Rabbit AI**
   - Logo: `app/branding/rabbit-ai-logo-120.png`
   - Fill in your support email.
   - While the app is in Testing, add your testers' Google accounts under Audience.
2. **Web client** (Clients → the one ending in `...b9g8.apps.googleusercontent.com`). Rename it `Rabbit AI Web`, then add:
   - Authorized JavaScript origin: `https://rabbit-ai-api.onrender.com`
   - Authorized redirect URI: `https://rabbit-ai-api.onrender.com/api/auth/callback/google`
3. **Android client** (Clients → Create client → Android), named `Rabbit AI Android`:
   - Package name: `com.rabbitai.app`
   - SHA-1: get it with `cd app/android && gradlew signingReport`, or:
     ```bash
     keytool -list -v -keystore "%USERPROFILE%\.android\debug.keystore" -alias androiddebugkey -storepass android -keypass android
     ```
   - Add one Android client for your debug SHA-1 and another for your release keystore. If you publish on Google Play, also add the Play App Signing SHA-1 from Play Console.

The app sends Google's ID token to the backend. The backend accepts it because the app requests the token for the **Web** client ID, which is also set in `GOOGLE_CLIENT_ID`.

## 4. Build the app

The app already defaults to the Render URL and your Web client ID (see `app/lib/core/config.dart`):

```bash
cd app
flutter pub get
flutter run                      # on a device, against Render
flutter build apk --release      # or: flutter build appbundle --release
```

To point the app at a local backend instead: `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8787` (the Android emulator's address for your PC).

## Updating

Push to `main` and Render redeploys automatically, running any new migrations first. Logs are under the service's **Logs** tab.

## Run locally

```bash
cd backend
npm install
npm run dev:node        # http://localhost:8787, reads backend/.env
```

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| First request takes ~30 s | The free plan sleeps after 15 min idle. Upgrade to Starter ($7/mo) to keep it awake. |
| Google sign-in: `ApiException: 10` / DEVELOPER_ERROR | The Android client's package name or SHA-1 doesn't match the build. Recheck step 3.3. |
| Google sign-in: `Invalid token` (401) | `GOOGLE_CLIENT_ID` on Render isn't the same Web client ID the app uses. |
| Deploy fails at `db:migrate` | `DATABASE_URL` is wrong, or the Neon password was rotated. Update it in Render's Environment tab. |
| "Rabbit Open Models aren't enabled" | That provider is Cloudflare Workers AI only. Use the Groq/Gemini free tier or your own keys. |

## Brand assets

The logo is drawn in code (`RabbitMark` in `app/lib/widgets/common.dart`). The launcher icons and the files in `app/branding/` come from `app/branding/generate_icons.py`. Rerun it from the `app/` folder with `python branding/generate_icons.py` after changing the design.

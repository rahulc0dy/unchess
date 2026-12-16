# Unchess accounts — design (online project 1 of 3)

## Why

Unchess should feel like chess.com: you sign in once, your name and progress belong to you rather than to one phone, and later you can play rated games against strangers. Today everything lives in `user://save.json` on one device. Online friend games use an anonymous guest token and a typed-in name.

This is the first of three projects the user agreed to, in this order:
1. **Accounts** (this document).
2. **Ranked matchmaking:** a queue per mode and time control, with server-held ratings.
3. **Social:** friends, challenges, game history, leaderboards.

Projects 2 and 3 build on the identity, the Go service and the database set up here. Nothing in this design should need rework for them.

## Goals

- **Sign-in sheet.** "Sign in with Google" uses Android's own account sheet inside the app (Credential Manager). This was the user's choice: "In-app sheet now".
- **Username.** After the first sign-in you pick a unique username once. It becomes your name everywhere: the Home header, online games, and later leaderboards.
- **Cloud progress.** Coins, XP, level, quests, achievements, cosmetics and Elo follow the account. Install on a new phone, sign in, and your progress is there.
- **Guests still play.** You can play offline and in friend games without signing in. Signing in is offered, never forced.
- **Online identity.** Online games played while signed in carry the account identity to the game server.
- **Lifecycle.** Sign out on a device, and delete the account from inside the app. Google Play requires in-app deletion for apps that create accounts.
- **Free hosting:** a Render free web service for the Go service, and a Neon free Postgres database.

## Non-goals (for this project)

- Matchmaking, server ratings, friends, history and leaderboards (projects 2 and 3).
- Sign-in methods other than Google, and the browser sign-in path.
- Real-money gems or purchases.
- iOS.
- A Play Store release build. That needs a release keystore and an AAB; the user sets this up later. This project only switches the Android export to Godot's Gradle build, because the sign-in sheet needs it.

## Anti-goals (failure even if it "works")

- **Weak security.** The user said: "do not make it insecure, keep security in mind also". The rules:
  - Google's ID token is verified on the server: signature, issuer, audience, expiry, and a single-use nonce.
  - Sessions are revocable.
  - Secrets never ship in the app.
  - Every endpoint is rate-limited.
  - Every rule has a test that fails if the protection is removed.
- **Lost progress.** Signing in must never silently wipe a player's progress (see "First sign-in" below).
- **Forced sign-in.** The game must not stop working offline, or for guests.
- **Leaked personal data.** Google account email and real name must not be shown to other players. The database stores only Google's stable account id (`sub`), not the email or name.

## Constraints

- **Engine and game server:** Godot 4.8 with typed GDScript; warnings are errors. The game server stays the headless Godot `MatchServer` (`src/net`). The user said "Go can handle" accounts, so accounts are a separate Go service.
- **Go and Postgres:** Go 1.27 is installed locally. Neon's Postgres goes in the region nearest Singapore (`ap-southeast-1`).
- **Android Gradle template:** Godot 4.8's template uses Gradle 8.14.5 and AGP with compileSdk/targetSdk 36 and minSdk 24. Gradle 8.14 does not run on the installed JDK 27, so a JDK 21 is needed for Android builds; Godot's `export/android/java_sdk_path` points at it.
- **Render free tier:**
  - Each service sleeps after about 15 idle minutes and takes about 50 s to wake. The app must show a "connecting" state, not an error, while a service wakes.
  - Free instance hours are shared across the workspace. The user also runs `cravyn-server`.
- **Render free Postgres** is deleted after 30 days. Don't use it.
- **Today's Android build:**
  - package `com.unchess.game`, debug keystore SHA-1 `79:2C:42:F2:25:22:0B:39:00:2A:98:53:4A:B3:32:55:03:06:C7:A4`;
  - live game server `wss://unchess-server.onrender.com`, which deploys from a branch on push.

## Approaches considered

### Sign-in

| Option | Trade-off |
|---|---|
| **Native sheet** (chosen) | Best feel: one tap, no browser. Costs: Gradle build, a small Kotlin plugin, and each signing key's SHA-1 registered with Google. Desktop needs a separate dev path. |
| Browser sign-in with a matching code | No build changes and works on desktop, but you leave the app and switch back. |
| Browser sign-in with a link back to the app | Needs the Gradle build anyway, for less benefit. |
| Google Play Games / username + password | Ruled out earlier. Play Games needs the Play Store; passwords need email for recovery. |

The user picked the native sheet.

### Where progress lives

| Option | Trade-off |
|---|---|
| **Cloud save** (chosen) | The account stores the same progress document `LocalBackend` already keeps, with a revision number. Rewards are still computed on the device, so a modified app could fake coins. Accepted while coins buy cosmetics only. |
| Server-authoritative economy | The Go service would compute every reward and game result. Much more work, and it breaks offline play against the computer. Needed only when gems cost real money, which is out of scope. |

Ranked ratings (project 2) will be server-authoritative. They come only from games the server referees.

### How the game server learns who you are

| Option | Trade-off |
|---|---|
| **Signed game ticket** (chosen) | Go signs a short-lived ticket with a secret shared with the game server; the game server verifies it with no database. Godot's `Crypto` supports HMAC-SHA256 (it has no Ed25519), so the ticket uses HMAC. |
| Game server calls Go per connection | Adds a network hop and a dependency on Go being awake for every hello. |

## The design

### What the player sees

**Profile screen**
- *Signed out:* a top card "Sign in with Google — Keep your progress on every phone" opens Android's account sheet.
- *Signed in:* the card shows the username, plus a "Signed in with Google" row. Its sheet has **Sign out** and **Delete account**. Deleting needs a confirmation that states what is lost.

**First sign-in**
1. Pick an account in the sheet.
2. The app shows "Connecting…", which covers the server waking.
3. **New account:** a "Choose your username" sheet. The field is prefilled with the current local name if it's valid. It shows live checking ("taken", "3–20 letters, digits or _"). Nothing else happens until a username is chosen; backing out signs out again.
4. **Progress:**
   - If the account has no cloud progress yet, this phone's progress is uploaded.
   - If the account already has progress, a sheet asks: "This account is level N with C coins. This phone is level n with c coins." The choices are **Use account progress** (default) and **Keep this phone's progress**, which overwrites the account. Whichever is replaced is kept as a local backup file, `user://save_backup_<unix>.json`. The other copy is never merged.

**Progress on each phone** *(Claude's call, after the builder check)*

The phone keeps one save per account (`user://save_<uid>.json`) and one guest save (`user://save.json`). The rules:
- **Signing in moves guest progress into the account.** If the account is new, or the player picks **Keep this phone's progress**, the guest save becomes the account's and the guest save starts fresh. This stops one set of coins being uploaded into several accounts.
- **Picking "Use account progress"** leaves the guest save as it was.
- **Signing out, switching accounts, a session the server rejects, and Delete account** all put the phone back on the guest save. No account's progress is ever offered as "this phone's progress" to another account.
- **Delete account** says this plainly: the account's progress is gone on every phone.

**What syncs** *(Claude's call)*
- **Synced:** progress (coins, XP, level, quests, achievements, cosmetics, Elo).
- **Not synced:** device settings, including the test switch "Unlock all modes" and sound. They stay on the phone.
- **Reset progress** while signed in resets the account, and the confirmation says it applies on every phone.

**Every launch while signed in**
- The app pulls the account's progress, and pushes after each change, with a short debounce.
- If the push loses a race (another device changed it): the app takes the account copy and shows a toast, "Progress updated from your other device". Unsynced changes since the last successful push are lost. That's rare and accepted.

**Elsewhere**
- **Home header:** the username, replacing "Player".
- **Online games:** your username, instead of the editable guest name.

**Offline and errors**
- Signed-in players can play offline; changes sync on the next launch or reconnect.
- Sign-in failures show plain messages: no network, cancelled (silent), server waking (keep waiting), Google error.

### Go service (`api/` in this repo)

**Endpoints.** All JSON over HTTPS; authenticated calls use `Authorization: Bearer <session>`.

| Endpoint | Does |
|---|---|
| `POST /v1/auth/nonce` | Returns a random nonce. It is stored hashed with a 5-minute expiry and is single-use. |
| `POST /v1/auth/google {id_token}` | Verifies the token: Google's published keys (cached by key id), `iss` is `accounts.google.com` or `https://accounts.google.com`, `aud` is the web client id, not expired, and `nonce` is an unused nonce, which is then consumed. Finds or creates the user by `sub`, starts a session, and returns `{session, user: {id, username or null}, has_save}`. |
| `GET /v1/me` | `{id, username}` |
| `POST /v1/me/username {username}` | Sets the username, once. Rules: 3–20 characters `[A-Za-z0-9_]`, unique ignoring case, not on a reserved list (admin, unchess, guest, system, moderator, support and similar). |
| `GET /v1/save` | `{revision, data}`, or 404 if there is none. |
| `PUT /v1/save {base_revision, data}` | Stores the save if `base_revision` matches, else 409 with the current `{revision, data}`. `data` is a JSON object of at most 64 KB. |
| `POST /v1/game-ticket` | `{ticket}`. Requires a username. |
| `POST /v1/auth/signout` | Revokes this session. |
| `DELETE /v1/me` | Deletes the user, sessions and save immediately. |
| `GET /healthz` | Health check. |

**Sessions**
- The session is an opaque 32-byte random token; only its SHA-256 is stored.
- Expiry is 90 days, extended on use.
- At most 10 live sessions per user; the oldest is revoked first.

**Game ticket**
- Format: `base64url(json{uid, name, exp}) "." base64url(HMAC-SHA256(TICKET_SECRET, payload))`, valid for 5 minutes.
- `TICKET_SECRET` is a 32-byte random secret set on both Render services and never shipped in the app.

**Database** (migrations live in the Go binary and run at startup)
- `users(id bigserial, google_sub text unique, username text, username_key text unique, created_at)`. `username_key` is the lowercased username.
- `sessions(id, user_id, token_hash unique, created_at, last_used_at, expires_at)`
- `nonces(hash primary key, expires_at)`
- `saves(user_id primary key, revision int, data jsonb, updated_at)`

**Abuse limits**
- Per client IP, using the client address Render's proxy forwards:
  - nonce and auth: 10 per minute;
  - save writes: 30 per minute;
  - everything else: 120 per minute.
- New users: 2,000 per day in total.
- Request bodies: 70 KB maximum.
- Timeouts on every request.
- Generic error messages: no internals, no stack traces.

**Configuration** (environment)
- `DATABASE_URL` (secret)
- `GOOGLE_WEB_CLIENT_ID`
- `TICKET_SECRET` (secret)
- `PORT` (set by Render)
- `DEV_LOGIN=1`, for local use only. It enables `POST /v1/auth/dev {name}` for desktop testing. The server refuses to start with `DEV_LOGIN=1` unless it listens on loopback, so it can never be on in production.

**Tests**
- Run against a throwaway Postgres in Docker.
- Google tokens are faked with a test signing key that the verifier is told to trust in tests.

### Godot game server changes

- `hello` may carry `ticket`. A valid ticket makes the peer's identity `u:<uid>` and its name the ticket's username.
- Invalid or expired tickets are refused with `bad_ticket`; the client then falls back to playing as a guest and says so.
- Guests (no ticket) keep working exactly as today.
- Reconnect, second-device "replaced" handling and seat ownership key off this identity, so one account in two places behaves like one guest token in two places does today.
- **Reconnects don't need Go** *(Claude's call)*. After accepting a ticket, the game server gives the client its own resume token for that identity, stored hashed like guest tokens are today. A dropped connection resumes with that token, so a sleeping Go service can't cost a player their game. The token lasts as long as the game server's memory of that player does.
- `TICKET_SECRET` comes from the environment. With no secret set, tickets are refused, so nothing is trusted by default.

### App changes

- **Android sign-in plugin:** a Godot v2 Android plugin, `UnchessSignIn`, written in Kotlin.
  - Source in `android/plugins/`; an `addons/` export plugin adds the AAR and the Maven dependencies (`androidx.credentials`, `credentials-play-services-auth`, `googleid`).
  - API: `sign_in(web_client_id, nonce)` → signal `(ok, id_token_or_error)`, plus `sign_out()`, which clears Credential Manager state.
  - It must use the "Sign in with Google" button flow, so that a phone with no saved account still gets the account picker.
- **`Account` autoload:**
  - State: signed out / connecting / needs username / signed in.
  - Keeps the session in `user://account.cfg`, which is private to the app on Android.
  - Wraps the Go endpoints.
  - Exposes `game_ticket()` for `Online`.
- **Progress sync:** the existing `LocalBackend` stays the in-game source of truth; a sync layer copies its document to and from the account. Screens don't change how they read progress.
- **Desktop debug builds:** a "Dev sign-in" with a typed name against a local Go server (`DEV_LOGIN`). Release builds never show it.
- **Settings:** a new project setting, `online/api_url`, defaulting to the deployed service. The debug-only override file works like `online/server_url` today.

### Setup the user does (Claude can guide in Chrome)

1. **Google Cloud project "Unchess":**
   - OAuth consent screen, external, basic scopes only (`openid`);
   - a **Web** client, whose id becomes `GOOGLE_WEB_CLIENT_ID` and the app setting;
   - an **Android** client for `com.unchess.game` with the debug SHA-1 above.
   - The release key's SHA-1 is added at Play Store time.
2. **Neon:** a free project in `ap-southeast-1`, giving `DATABASE_URL`.
3. **Render:** a new free web service `unchess-api` from this repo, Docker, Singapore, with the env vars above. `TICKET_SECRET` is also added to `unchess-server`.

### Left to the builder

- Go module layout, router (the standard library's `net/http` patterns are enough), the Postgres driver (pgx is fine), and the JWKS cache details.
- The Kotlin plugin's internals, and how the export plugin registers it.
- Exact UI layout of the new sheets, within the existing UiKit look.
- The debounce interval for pushes; anything from 1 to 5 s.
- Installing JDK 21 and the Gradle template (the user approves the downloads first).

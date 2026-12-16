# Chess RPG

A Godot 4.8 chess game with an RPG layer on top: **Standard**, **Dice** and **Uno Chess**, plus XP and levels, coins, daily, weekly and side quests, achievements, per-mode Elo with rank tiers, and a cosmetics shop.

It is built for Android phones in portrait, and also runs on desktop. v1 is offline: you play the computer (Easy, Medium or Hard) or a second player on the same phone. Every clock from Bullet 1+0 to Classical 30+0 is offered, plus **No clock** for relaxed games (Uno Chess leaves Time Steal out of the deck when there is no clock). Against a person the computer pauses about a second before each move so you can follow it. The code is laid out so that online multiplayer can replace the offline parts without touching the screens.

- Design: [docs/superpowers/specs/2026-12-16-chess-rpg-design.md](docs/superpowers/specs/2026-12-16-chess-rpg-design.md)
- Build plan: [docs/superpowers/plans/2026-12-16-chess-rpg.md](docs/superpowers/plans/2026-12-16-chess-rpg.md)

## Run

```bash
godot --path .
```

Open the project in the editor with `godot -e --path .`. Your progress is saved to `user://save.json`, which on Linux is `~/.local/share/godot/app_userdata/Chess RPG/save.json`.

Uno Chess unlocks at level 10 and Dice Chess at level 15. To try them right away, turn on **Profile → Settings → Unlock all modes**.

## Android

The project exports a debug APK for arm64 and 32-bit ARM phones (Android 7 and newer):

```bash
godot --headless --path . --export-debug "Android" build/chess-rpg.apk
```

Install it on a phone with USB debugging turned on:

```bash
~/Android/Sdk/platform-tools/adb install -r build/chess-rpg.apk
```

This needs, once per machine:
- Godot's export templates for 4.8 in `~/.local/share/godot/export_templates/4.8.stable/`.
- The Android SDK in `~/Android/Sdk` with `platform-tools`, `build-tools;36.1.0` and `platforms;android-36`.
- A JDK (OpenJDK 27 works) and a debug keystore. Godot reads their paths from `export/android/*` in the editor settings.

The preset lives in `export_presets.cfg` (package `com.chessrpg.game`, portrait, vibrate permission only). For a Play Store release you need your own release keystore, a Gradle build to produce an AAB, and a new package name you own.

## Tests

```bash
godot --headless --path . --import
```

```bash
godot --headless --path . -s tests/run_tests.gd
```

To run one test file, pass its name after `--`, for example `-- test_uno`. The runner prints `ALL PASSED (n)` and exits with 0. Any script or engine error during a test counts as a failure.

The suite covers:
- **Move generation:** perft counts on four reference positions.
- **Game endings:** checkmate, stalemate and the draw rules.
- **Modes:** every Dice rule and every Uno card.
- **Determinism:** the same seed gives the same dice rolls and the same deck.
- **Computer opponent:** AI-vs-AI games in every mode.
- **Rewards:** economy, levels, Elo, quests and achievements.
- **Saving:** save file handling, including corrupt files, midnight resets and clocks that move backwards.
- **Screens:** every screen is built and run headless.
- **Online:** what each player may see, the command whitelist, and a real server with real clients over loopback (`test_protocol`, `test_net`, `test_online_ui`). The loopback tests cover games, reconnects, timeouts and abuse.

To render every screen to PNG files (this briefly opens a window and uses a throwaway save):

```bash
godot --path . --resolution 720x1280 -s tests/tools/screenshot.gd -- /tmp/shots
```

## Layout

| Folder | What lives there |
|---|---|
| `src/core/` | Pure rules: `Board` (FEN, move generation, make/undo, draws, SAN), `Piece`, `Move`, `SeededRng`. No Nodes. |
| `src/match/` | `GameMatch`, the single authority for one game. Commands go in and events come out. Also contains the mode handlers (`StandardMode`, `DiceMode`, `UnoMode`), `Cards`, `MatchConfig`, `MatchStats` and `AIController`. |
| `src/ai/` | `ChessAI`: an alpha-beta search with quiescence, plus card and discard choices for Uno Chess. |
| `src/meta/` | Data tables and pure rules: `Economy`, `Elo`, `QuestDefs`, `AchievementDefs`, `Cosmetics` and `GameResult`. |
| `src/backend/` | The `Backend` interface and `LocalBackend` (a JSON save file). |
| `src/net/` | Online play. `Protocol` covers message checks and per-player views. `MatchServer` and `NetRoom` are the server. `NetClient` is the connection, `MirrorMatch` the app's copy of an online game, and the `Online` autoload ties them together. |
| `server/` | The dedicated server scene and its Dockerfile. |
| `scenes/` | UI only. Screens build their controls in code with `UiKit` (design tokens, widgets, screen frame, sheets). `Art` turns the SVG pieces and icons into textures at the phone's pixel density, and `Sfx` makes the sounds. |
| `assets/` | Font, pieces, icons and the app icon (`tests/tools/make_icon.gd` regenerates it). |
| `tests/` | The headless test runner and one test file per area. |

## Playing online

Two people can play any mode online: one picks **Friend online** in New game and shares the 6-letter code, and the other enters it under **Play a friend** on Home. Friend games are unrated for now. Accounts, matchmaking and online rewards come later, with accounts in Go.

### How it works

- **The server is the referee.** A headless Godot server (`server/server_main.tscn`) runs the real `GameMatch` for every game. The same `src/core` and `src/match` code runs offline too, so the rules can't drift apart.
- **Clients are not trusted.** Phones send commands such as `move` or `play_card`. The server:
  - checks each command against a whitelist (`Protocol.sanitize_command`);
  - takes the seat from the connection, never from the message;
  - runs every clock itself;
  - aborts a game if nobody makes a first move within a minute.
- **Each player sees only their own view** (`Protocol.view_for`). It never includes the random seed, the deck order or the opponent's Uno hand, only a card count. Under Fog of War, the opponent's pieces and moves are hidden until the fog lifts.
- **The app shows views; it does not decide them.** `MirrorMatch` fills itself from those views, so the game screen works the same as offline.
- **Dropped connections:**
  - The app reconnects by itself and the server gives the player their seat back.
  - Anyone away for more than 60 s loses by abandonment.
  - Clocks start once both players have moved, so you can share the code without losing time.

### Security

- **Identity:** each phone gets an anonymous guest token, 256 random bits. The server stores only its SHA-256 hash. The app keeps the token in its private storage and never logs it.
- **Transport:** release builds connect only over `wss://` and check the certificate. Debug builds may also use `ws://` to this machine or a private network address, for testing.
- **Server limits:**
  - message size (2 KB) and message rate (closes floods)
  - connections per address and in total
  - time to finish the handshake and say hello, and time allowed idle
  - new guests per address
  - wrong codes per connection, per address and server-wide (stops code guessing)
  - number of open rooms
  - draw offers per game
- **Codes:** room codes come from a secure random source, use no look-alike characters, and expire after 10 minutes.
- **Tests:** `tests/test_net.gd` runs all of this over real sockets, junk and floods included.

### Run a server

```bash
godot --headless --path . --scene res://server/server_main.tscn
```

It listens on port 8787. Environment variables:
- `PORT`: the port to listen on.
- `BIND`: the address to bind to.
- `PROXIED=1`: set this behind a reverse proxy. Every connection then shares the proxy's address, so per-address limits are turned off; the other limits still apply.
- `TLS_CERT` and `TLS_KEY`: PEM files, to serve `wss://` directly.

To try it on your phone:
1. Run the server on your computer.
2. Install a **debug** APK on the phone.
3. In Profile, open **Online server** and enter `ws://<your computer's LAN address>:8787`.

### Deploy

1. **Export the server:**

   ```bash
   godot --headless --path . --export-release "Linux Server" build/server/chess-server.x86_64
   ```

   The result is a single 77 MB file. It runs on any 64-bit Linux, and `server/Dockerfile` wraps it in a small image.
2. **Choose a host:**
   - **Oracle Cloud Always Free VM** (always on):
     - Run the binary as a service, or run the container.
     - Get a certificate with certbot, then set `TLS_CERT` and `TLS_KEY`. Serving TLS directly keeps the per-address limits working.
     - Open the port in the VM's firewall and in the cloud security list.
   - **Render free web service** (fine for testing; it sleeps after 15 idle minutes):
     - Render builds from git, and `build/` is git-ignored. So push the image to a registry, such as GitHub Container Registry, and deploy it as an image.
     - Set `PROXIED=1`. Render provides `wss://` and sets `PORT`.
3. **Point release builds at it:** in Project Settings, set **Online > Server Url** to your `wss://` address before exporting the APK. Release builds ignore the Profile setting.

### Still to come

- **Accounts:** guest tokens are ready to link to a Go account service later. The server keeps guests and games in memory, so a restart ends games in progress.
- **Rewards and ratings:** all coins, XP, Elo, quests and purchases still go through `Backend`, and callers always `await` it. Online rewards need an `HttpBackend` that talks to the Go service. That service must compute rewards from the server's own game record (`GameResult` shows the fields) rather than from the client.
- **Data model:** the save file mirrors the planned tables: `user`, `games`, `user_achievements`, `user_quests`, `user_cosmetics` and `transactions`.
- **Not built yet:** gems, the season pass, tournaments and emotes already exist in the data model and the shop, marked "Coming soon". Real-money purchases need a store integration and server-side receipt checks.

## Rule decisions

The plan note left these rules open, so they were decided here. The full list is in the design doc.

- **+2 and +4 Moves give the opponent extra moves**, as the note words it. That usually helps them. To make the card give *you* the extra moves instead, flip `Cards.PLUS_TARGETS_OPPONENT`.
- **A turn with several moves ends as soon as you give check.** This covers Dice turns, +2/+4 and Skip. Kings are never captured, so card effects can't produce an impossible position.
- **Two players on one device is unrated:** no coins, XP, Elo or quest progress.
- **Level curve:** `100 × level^1.4`, as the note's formula says. The note's example numbers don't match the formula; the setting to change is `Economy.LEVEL_CURVE_EXP`.

## Credits

- **Nunito** typeface by the Nunito Project Authors, SIL Open Font License 1.1 (`assets/fonts/Nunito-OFL.txt`).
- **Chessnut** pieces by Alexis Luengas, Apache License 2.0 (`assets/pieces/chessnut/LICENSE.txt`).
- **Lucide** icons, ISC License (`assets/icons/LICENSE.txt`).
- **DejaVu Sans** is kept as a fallback font for symbols.
- Sounds are generated in code, so there are no sound files to credit.

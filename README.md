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
| `scenes/` | UI only. Screens build their controls in code with `UiKit` (design tokens, widgets, screen frame, sheets). `Art` turns the SVG pieces and icons into textures at the phone's pixel density, and `Sfx` makes the sounds. |
| `assets/` | Font, pieces, icons and the app icon (`tests/tools/make_icon.gd` regenerates it). |
| `tests/` | The headless test runner and one test file per area. |

## Going online later

The game is built so that multiplayer replaces parts instead of rewriting them:

1. **Commands in, events out.** Players act only through `GameMatch.submit(seat, {type: "move", uci: "e2e4"})` and its other command types. Everything that happens comes back as plain-Dictionary events. A network layer can send both as JSON:
   - The server runs the authoritative `GameMatch`.
   - Clients send commands and render the events the server sends back.
   - A `NetworkController` takes the place of `AIController` for the remote seat.
2. **Seeded randomness.** Dice and deck shuffles use `SeededRng`, a portable xorshift32 seeded from `MatchConfig.seed`. A server, whether headless Godot or a Go port, reproduces every roll and shuffle exactly, so clients can't fake them. The computer opponent uses its own RNG and never disturbs the match RNG.
3. **One backend gateway.** All coins, XP, Elo, quests, achievements and purchases go through `Backend`, and callers always `await` it. To go online:
   - Write an `HttpBackend` that calls your Go service.
   - Construct it in `src/services.gd` instead of `LocalBackend`.
   - Have the server compute rewards from its own game record (`GameResult` shows the fields it needs) rather than trusting the client.
4. **The save file mirrors the planned tables:** `user`, `games`, `user_achievements`, `user_quests`, `user_cosmetics` and `transactions`. Every change to coins or gems is a transaction row.
5. **Where to run the game logic online.** You have two options:
   - Run Godot headless as the match server and reuse `src/core` and `src/match` unchanged.
   - Port the rules to Go and check the port against the same perft numbers and test positions.

Gems, the season pass, tournaments and emotes already exist in the data model and the shop, marked "Coming soon". Real-money purchases need a store or payment integration and server-side receipt checks.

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

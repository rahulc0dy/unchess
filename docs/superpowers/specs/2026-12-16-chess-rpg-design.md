# Chess RPG — Godot Design (v1: offline, online-ready)

Source game plan: `/data/Documents/Obsidian Vault/Chess Game.md` (the "plan note").

## Intent

Build the plan note's game — "chess.com meets a mobile RPG" — in Godot 4.8.
The long-term goal is **online multiplayer** with a Go + PostgreSQL backend and
real-money gems. v1 is **offline** (vs computer, or two players on one screen),
so the progression loop can be played and tuned now. The code must be shaped so
going online later is a swap of parts, not a rewrite.

## Goals

- Standard Chess with all rules (castling, en passant, promotion, check/mate,
  stalemate, 50-move, threefold, insufficient material) and the 4 time controls.
- Dice Chess and Uno Chess exactly as the plan note defines them, with the
  gaps filled by the calls listed below.
- Meta layer: XP/levels, coins, gems (balance only), daily login, daily/weekly
  quests with rerolls, the 4 side-quest chains, all listed achievements,
  per-mode Elo with rank tiers, level-up rewards and mode unlocks, a coin shop
  for board themes and piece skins.
- Computer opponent at 3 difficulties for all three modes.

## Non-goals (v1)

- Networking, accounts, matchmaking, servers.
- Real-money purchases, season pass content, tournaments, emotes
  (placeholder screens only; data model ready for them).
- Fog of War Chess / Chess960 / King of the Hill (roadmap; engine should not
  block them).

## Anti-goals

- Game rules, randomness, or rewards living in UI scenes (would block online).
- Any gameplay advantage bought with gems.
- Unseeded randomness in match logic (a server could not reproduce it).

## Approaches considered

- **A. Simple Godot-style** (logic inside scenes) — fastest, but online would
  need the logic pulled back out: near-rewrite. Rejected.
- **B. Server-shaped, run locally** — pure rules engine, command-driven match,
  seeded RNG, one backend gateway with a local implementation. ~20–30% more
  structure. **Chosen by the user.**
- **C. Rules in Go + local server now** — single source of truth, but needs a
  server to play offline and two codebases from day one. Rejected.

## Architecture (approach B)

```
src/core/      Pure rules. RefCounted classes, no Node/scene dependencies.
               board, move generation, legality, draw detection, FEN, SAN,
               seeded RNG, dice rules, card rules.
src/match/     Match = the single authority for one game.
               accepts Commands, validates, mutates state, emits Events.
               Controllers feed it commands: HumanController (UI),
               AIController, later NetworkController.
src/ai/        Alpha-beta search over core; mode-aware (dice/card choices).
src/meta/      Data tables (economy, XP, quests, achievements, cosmetics)
               and pure evaluators (Elo, level curve, quest/achievement checks).
src/backend/   Backend interface: profile, wallet, quests, achievements,
               shop, report_game_result(). LocalBackend saves user://.
               Later: HttpBackend talking to the Go server.
scenes/        UI only. Reads state, sends commands, animates events.
tests/         Headless test runner (perft, rules, modes, meta).
```

Rules that make online a swap:

1. **Commands in, events out.** Every action is a plain Dictionary command
   (`move`, `play_card`, `discard`, `roll`, `resign`, `offer_draw`,
   `claim_timeout`). The Match validates and answers with events
   (`moved`, `card_played`, `dice_rolled`, `turn_changed`, `game_over`, …).
   UI never mutates state. A network layer can serialize both as JSON.
2. **Seeded RNG.** Dice and deck shuffles use a portable xorshift32 RNG seeded
   per match, so a server (Godot headless or a Go port) reproduces them.
3. **Backend owns rewards.** The UI sends a `GameResult` record
   (mode, time control, result, per-game stats) to `Backend.report_game_result`.
   The backend computes coins, XP, Elo, quest and achievement progress and
   returns what changed. Online, the server does this from its own record.
4. **Transaction log.** Every coin/gem change is a transaction row
   (`type, amount, currency, source, created_at`), matching the plan's table.
5. **Data tables mirror the plan's PostgreSQL tables** (users, games,
   achievements, user_achievements, quests, user_quests, cosmetics,
   user_cosmetics, transactions), stored as JSON locally.

## Screens

Main menu (coins, gems, level, XP bar, login streak) → Play setup
(mode, time control, opponent: Computer Easy/Medium/Hard or Local 2-player,
colour) → Game (board, clocks, move list, dice panel / card hand, resign/draw)
→ Results (rewards, level-ups, quest/achievement popups) → Quests (daily,
weekly, side chains, reroll) · Achievements · Profile (Elo + rank badges per
mode, stats) · Shop (board themes, piece skins; gem items and season pass
shown as "coming soon").

Pieces are drawn with the bundled DejaVu Sans chess glyphs; piece skins and
board themes are colour/outline palettes.

## Economy and progression (from the plan note)

- Win rewards by time control: Bullet 10c/20xp, Blitz 20c/35xp,
  Rapid 35c/60xp, Classical 60c/100xp. Loss = 30%. Same table for all modes.
- Level curve `100 × level^1.4`, level-up coins `50 × level`, unlocks at the
  listed milestones (Uno at 10, Dice at 15, cosmetics every 5 levels, frame 25,
  skin 50, title 100).
- Daily login 15c, streak tracked for Early Bird / Dedicated.
- 3 daily quests (local midnight), 2 weekly (Monday), 1 free reroll/day then 50c.
- Achievement and quest rewards exactly as listed.
- Separate Elo per mode (standard, uno, dice), start 1000, K=32. Computer
  opponents have fixed ratings: Easy 800, Medium 1200, Hard 1600.
- A developer setting unlocks all modes (for testing).

## Builder calls (gaps in the plan note, decided here)

**General**
- The plan has two XP tables that disagree. v1 uses the per-time-control
  table (win XP, 30% on loss), plus +20 XP for checkmate in under 15 moves.
  Daily/weekly quest and achievement XP as listed.
- The plan's example level numbers (Level 5→6: 380 XP, …) don't match its
  formula (`100 × 5^1.4 = 952`). v1 uses the formula; it's one constant to tune.
- Draws give 50% of the win reward.
- Local 2-player games are unrated: no coins, XP, Elo, or quest progress
  (prevents farming against yourself). Computer games are rated.
- Gems: balance, transaction log and "coming soon" shop entries only.

**Multi-move turns (Dice, +2/+4 Moves, Skip)**
- Every single move must be legal on its own (never leave your own king in
  check). The king is never captured.
- An extra-move sequence **ends immediately when the mover gives check**, so the
  opponent always gets to answer check.
- Checkmate/stalemate are judged when it becomes a player's turn.

**Dice Chess**
- Die 1 = 6 means one move with any piece.
- In check: one normal move to escape, dice ignored for that turn.
- No legal move for the rolled piece: re-roll Die 2 once, then skip.
- Mid-sequence, if the rolled piece type has no legal move left, the turn ends.

**Uno Chess**
- Start with 5 cards; draw 1 after each of your turns; max hand 7: at 7 you
  choose a card to discard before drawing. Max 1 card per turn, played before
  your move.
- Deck weights (per 100): Skip 12, Reverse 8, +2 Moves 10, +4 Moves 3,
  Shield 12, Piece Freeze 10, Pawn Storm 10, Wild Promote 7, Time Steal 10,
  Fog of War 9, Mirror 9. Reshuffled when empty.
- **Skip**: after your move, your opponent's next turn is skipped (you move
  again) — cancelled if your move gives check.
- **Reverse**: for the next 3 turns of each player, each controls the other
  colour's pieces. A checkmate always wins for the player who delivered it.
  *(Simplified, testable reading of "swap sides for 3 turns".)*
- **+2 / +4 Moves**: the opponent's next turn has 2 / 4 moves (they choose
  them, ends early on giving check).
- **Shield**: arms a shield; the next card your opponent plays against you
  is cancelled (both cards discarded).
- **Piece Freeze**: choose a non-king piece type; the opponent can't move it
  for their next 2 turns. If that leaves them no legal move, the freeze is
  ignored for that turn (no fake stalemates).
- **Pawn Storm**: this turn, any of your pawns may advance 2 squares from any
  rank if both squares are empty (no en passant from these).
- **Wild Promote**: promote any of your pawns to Q/R/B/N; this **is** your move
  for the turn (so it can deliver checkmate — "Wild Thing" achievement).
- **Time Steal**: move 30 s from the opponent's clock to yours.
- **Fog of War**: during the opponent's next turn your pieces are hidden on
  their screen. Vs computer, the computer plays at reduced depth that turn.
- **Mirror**: after the opponent's next move (from→to), if you have the same
  piece type on the rank-mirrored `from` square and the mirrored move is
  legal and doesn't give check, it's played automatically for you;
  otherwise it fizzles.
- Cards can never make an illegal move legal.

## Testing

Headless runner (`godot --headless -s tests/run_tests.gd`):
perft on standard positions (start depth 3 = 8,902; Kiwipete depth 2 = 2,039;
plus en passant / promotion / castling positions), draw rules, every dice rule
and card effect, determinism (same seed → same game), Elo, level curve,
quest/achievement evaluation, save/load round trip.

## Left to the builder

Visual styling, animations, exact layout, AI evaluation details, file-level
structure inside each folder.

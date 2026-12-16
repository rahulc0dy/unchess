# Online friend games — design

## Intent
Multiplayer is the game's main goal. Step 1 lets two people play any mode online
by sharing a short code, the way you'd challenge a friend on chess.com. Accounts,
matchmaking and rated online play come later, with the Go + PostgreSQL backend
handling accounts. Security matters from the start.

## Goals
- A player creates a game (mode, clock and colour, as in New game) and gets a 6-character code. A friend enters the code and the game starts on both phones.
- Standard, Dice and Uno Chess all work online, with the same screen as offline play.
- The server is the referee. It runs the real `GameMatch`, accepts only valid commands from the right player, and runs the clocks.
- Each player receives only what they're allowed to see.
- A dropped connection can come back within 60 s. After that the game is lost by abandonment.
- Rematch from the results sheet, with colours swapped.

## Non-goals (step 1)
- Accounts, login, matchmaking with strangers, rated online games, and online rewards (coins, XP, quests). Friend games are unrated and pay nothing, like local two-player games. Paying rewards would need the server to own the economy, and that arrives with accounts.
- Chat, spectators, move takebacks.

## Anti-goals
- A modified client that can see hidden information: the opponent's Uno hand, the deck order, the random seed, or pieces hidden by Fog of War.
- A modified client that can move for the opponent, play an illegal move, or stop the clock.
- A server that is easy to knock over with junk or a flood of messages.
- Tokens sent in clear text in release builds.

## Approaches considered
1. **Headless Godot game server (chosen).** It reuses `GameMatch` and the mode files unchanged, so offline and online rules can't drift apart. It's a heavier process than Go, but a single small VM handles many games.
2. **Go game server.** Fits the long-term backend, but means rewriting all three rule sets and keeping two copies in sync. Go stays the right home for accounts later.
3. **Relay with no server (for example Supabase realtime).** Cheapest, but each phone holds the full game and could cheat or peek. Ruled out by the security goal.

## Design
- **Transport.** WebSocket with JSON text messages. In release builds the client accepts only `wss://` (TLS with certificate checks). `ws://` is allowed only to localhost or a private LAN address, and only in debug builds. In production, TLS ends at the host's proxy (Render) or at Caddy (Oracle VM).
- **Identity.** An anonymous guest. On first `hello` the server issues a random 256-bit token. The phone keeps it in `user://`. The server stores only its SHA-256 hash. The token proves "same guest" on reconnect. Later it can be linked to a Go account.
- **Rooms.**
  - Codes are 6 characters from a 31-character alphabet with no look-alike characters (about 887 million possibilities), drawn from the system's secure random source.
  - A waiting room expires after 10 minutes. Each guest can have at most one open room.
  - Wrong codes are rate-limited per connection and per IP address.
  - The server draws the game's seed, which never leaves it.
- **Authority.** Clients send commands (`move`, `play_card`, `discard`, `resign`, the draw commands).
  - The server first checks every command against a whitelist, with types, ranges and formats checked: a UCI pattern, integer ranges, square names.
  - It then calls `GameMatch.submit` for the sender's own seat. The seat comes from the connection, never from the message.
  - Clocks tick on the server only. The client counts down locally for display and never ends a game itself.
- **Per-player view.** After every change the server sends each player a view built for their seat:
  - Public information: board, clocks, move list, captured pieces, effects, dice.
  - That player's own Uno hand.
  - Only counts for the opponent's hand and the deck.
  - Their own legal moves, when it's their turn.
  - Under Fog of War: the opponent's pieces are removed from the board, and the opponent's moves made during the fog are shown as "?" until the fog lifts.
  - Events are filtered the same way; a drawn card is hidden from the opponent.
- **Client.** A `MirrorMatch` (a `GameMatch` filled from views) drives the existing game screen unchanged. Its `submit` sends to the server, and refusals come back as an event the screen shows.
- **Server hardening.**
  - Message size limits, with oversized messages closing the connection.
  - Per-connection message rate limits, with floods closing the connection.
  - A cap on connections in total and per IP, and a cap on new guests per IP.
  - Timeouts for the handshake, for sending `hello`, and for idle connections.
  - Safe JSON parsing and length-limited, cleaned-up player names.
  - Draw-offer spam control.
  - Tokens never appear in logs.
- **Running it.** The same project runs as the server with `godot --headless --path . -- --server`, or as an exported dedicated-server build. The port comes from `$PORT` (default 8787) and data lives in `$DATA_DIR`. A Dockerfile packs the exported build. The Android app gains the Internet permission.

## Known limits
- **Leaks the offline game shares.** Legal-move hints under Fog can reveal a hidden piece: a pawn's diagonal move is only legal as a capture. The same is true offline.
- **Guests and games live in memory.** A server restart ends games in progress and forgets guests (the app just gets a new guest). Both move to Go + Postgres with accounts.
- **Behind a proxy (Render, Caddy) the server can't see client addresses**, because Godot doesn't expose request headers. Set `PROXIED=1` there: per-address limits switch off, and the per-connection, per-guest and server-wide limits remain. Serving TLS directly from the server (`TLS_CERT`/`TLS_KEY`) keeps real addresses.
- **Clocks start after both players' first moves.** A game where someone never makes a first move is aborted after 60 s.

## Left to the builder
Exact UI copy, the lobby layout, reconnect back-off timings and log format.

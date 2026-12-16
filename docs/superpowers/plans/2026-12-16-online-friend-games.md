# Online Friend Games Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:executing-plans to carry this out task by task.

**Goal:** two people play any mode online by sharing a 6-character code. A headless Godot server is the referee.

**Architecture:** WebSocket + JSON. The server runs the real `GameMatch` per room and sends each player a filtered view. The client mirrors views into a `MirrorMatch` that the existing game screen renders.

**Tech stack:** Godot 4.8 GDScript, `TCPServer` + `WebSocketPeer`, `Crypto` / `HashingContext`.

**Spec:** `docs/superpowers/specs/2026-12-16-online-friend-games-design.md`

## Global constraints
- The seed, the deck order and the opponent's Uno hand never leave the server.
- A command's seat comes from the connection, never from the message.
- Release builds accept only `wss://`.
- No token in any log line.
- All tests run headless: `godot --headless --path . -s tests/run_tests.gd`.

## Review focus
1. Malformed JSON, wrong types, huge numbers and unknown commands must be rejected without engine errors.
2. A client acting out of turn or for the other seat must be rejected.
3. Under Fog, hidden pieces and moves must stay hidden in the view and in events.
4. Disconnects, reconnects and timeouts must not leave a room stuck or let anyone act twice.
5. A flood of messages, oversized messages or code guessing must be cut off.

### Task 1: Protocol (`src/net/protocol.gd`, tests `tests/test_protocol.gd`)
- Produces:
  - `Protocol.VERSION`
  - `sanitize_name(s) -> String`
  - `sanitize_command(d) -> Dictionary` (empty means rejected)
  - `view_for(gm, seat, hidden_moves: Array) -> Dictionary`
  - `filter_event(ev, seat, gm) -> Dictionary` (empty means drop)
  - `new_code() -> String`, `valid_code(s) -> bool`
  - `url_allowed(url, debug) -> bool`
  - `parse(text) -> Dictionary`
- Tests:
  - The view has no seed, no opponent hand and no deck order.
  - Fog strips the opponent's pieces and redacts their moves.
  - A drawn card is hidden from the opponent.
  - The command whitelist rejects junk.
  - Names are cleaned.
  - The URL policy holds.

### Task 2: Mirror (`src/net/mirror_match.gd`, tests in `tests/test_protocol.gd`)
- Consumes the Task 1 view.
- Produces:
  - `MirrorMatch.apply(view, events)`, which emits events.
  - Overrides of `submit`, `legal_moves`, `awaiting`, `tick` and `side_to_move_in_check`.
- `GameMatch.side_to_move_in_check()` is added, and the game screen uses it.
- Test: a real game's view applied to a mirror gives the screen the same answers for current seat, awaiting, legal moves, Uno hand and dice.

### Task 3: Server (`src/net/match_server.gd`, `src/net/room.gd`, `server/server_main.gd`)
- Covers guests (hashed tokens in a JSON file), rooms, command flow, server clocks, reconnect grace, abandonment, rematch, and all limits.
- Tests (`tests/test_net.gd`, real sockets on a random local port):
  - Create and join.
  - A move updates both players.
  - Out-of-turn and illegal moves are refused.
  - An opponent's hand never appears in raw traffic.
  - A message before `hello` closes the connection, and so does an oversized message.
  - A flood closes the connection.
  - Code guessing is locked out.
  - Reconnecting with the token resumes the seat.
  - A disconnect past the grace period loses by abandonment.
  - Timeouts are decided by the server.

### Task 4: Client (`src/net/net_client.gd`)
- Covers connect (URL policy), `hello` with the stored token, create, join, cancel, sending commands, receiving views and events, opponent presence, and reconnect.
- Tests go in `tests/test_net.gd`, which drives two clients against the server.

### Task 5: UI
- A "Friend online" opponent in New game.
- A "Play a friend online" row on Home.
- An `online` lobby screen: share the code with copy, enter a code, waiting, errors.
- The game screen in online mode: a mirror match, no AI, opponent presence pill, leave means resign, draw offers to the other phone, rematch through the server, a server URL setting in Profile (debug builds only).
- Smoke tests for the lobby and the online game screen.

### Task 6: Shipping
- Android Internet permission.
- A Linux dedicated-server export preset.
- `server/Dockerfile`.
- README sections: running the server, deploying to Render and Oracle, the security model.

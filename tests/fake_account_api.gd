extends AccountApi
## The accounts service in memory, answering the same routes and error codes as
## api/internal/httpapi (see the route table in docs/superpowers/plans/2026-12-16-accounts.md).

var users := {}          # uid -> {sub, username}
var by_sub := {}         # sub -> uid
var sessions := {}       # session -> uid
var saves := {}          # uid -> {revision, data}
var nonces := {}         # nonce -> true
var next_uid := 9001
var delay_s := 0.0       # pretend the server is waking up
var down := false        # no network
var calls: Array = []    # [method, path, body] of every request
var last_put := {}       # body of the last PUT /v1/save


func request(method: HTTPClient.Method, path: String, body = null, as_session = null) -> Dictionary:
	calls.append([method, path, body])
	if delay_s > 0.0:
		if delay_s > timeout_s:
			await Engine.get_main_loop().create_timer(timeout_s).timeout
			return {"status": 0, "body": {}}
		await Engine.get_main_loop().create_timer(delay_s).timeout
	else:
		await Engine.get_main_loop().process_frame
	if down:
		return {"status": 0, "body": {}}
	var auth := str(as_session) if as_session is String else session
	var who := str(sessions.get(auth, ""))
	match [method, path]:
		[HTTPClient.METHOD_POST, "/v1/auth/nonce"]:
			var n := "nonce-%d" % nonces.size()
			nonces[n] = true
			return _ok({"nonce": n})
		[HTTPClient.METHOD_POST, "/v1/auth/google"]:
			var parts := str(body.get("id_token", "")).split("|")
			if parts.size() != 2:
				return _err(401, "bad_token")
			if not nonces.has(parts[1]):
				return _err(401, "bad_nonce")
			nonces.erase(parts[1])
			return _start_session(parts[0])
		[HTTPClient.METHOD_POST, "/v1/auth/dev"]:
			return _start_session("dev:" + str(body.get("name", "")))
	if who == "":
		return _err(401, "no_session")
	match [method, path]:
		[HTTPClient.METHOD_GET, "/v1/me"]:
			return _ok({"id": who, "username": users[who].username})
		[HTTPClient.METHOD_POST, "/v1/me/username"]:
			var name := str(body.get("username", ""))
			if users[who].username != null:
				return _err(409, "username_set")
			if not RegEx.create_from_string("^[A-Za-z0-9_]{3,20}$").search(name):
				return _err(400, "invalid_username")
			if name.to_lower() in ["admin", "uncastle", "unchess", "guest"]:
				return _err(400, "reserved_username")
			for u in users.values():
				if u.username != null and str(u.username).to_lower() == name.to_lower():
					return _err(409, "username_taken")
			users[who].username = name
			return _ok({"id": who, "username": name})
		[HTTPClient.METHOD_GET, "/v1/save"]:
			if not saves.has(who):
				return _err(404, "no_save")
			return _ok(saves[who].duplicate(true))
		[HTTPClient.METHOD_PUT, "/v1/save"]:
			last_put = body.duplicate(true)
			if not (body.get("data") is Dictionary):
				return _err(400, "bad_save")
			var cur: int = saves[who].revision if saves.has(who) else 0
			if int(body.get("base_revision", -1)) != cur:
				var r := _err(409, "conflict")
				r.body.merge(saves.get(who, {"revision": 0, "data": {}}).duplicate(true))
				return r
			saves[who] = {"revision": cur + 1, "data": (body.data as Dictionary).duplicate(true)}
			return _ok({"revision": cur + 1})
		[HTTPClient.METHOD_POST, "/v1/game-ticket"]:
			if users[who].username == null:
				return _err(409, "needs_username")
			return _ok({"ticket": "ticket-for-" + who, "expires_in": 300})
		[HTTPClient.METHOD_POST, "/v1/auth/signout"]:
			sessions.erase(auth)
			return _ok({})
		[HTTPClient.METHOD_DELETE, "/v1/me"]:
			for s in sessions.keys():
				if sessions[s] == who:
					sessions.erase(s)
			by_sub.erase(users[who].sub)
			users.erase(who)
			saves.erase(who)
			return _ok({})
	return _err(404, "not_found")


func _start_session(sub: String) -> Dictionary:
	if not by_sub.has(sub):
		var id := str(next_uid)
		next_uid += 1
		by_sub[sub] = id
		users[id] = {"sub": sub, "username": null}
	var uid: String = by_sub[sub]
	var s := "session-%d" % (sessions.size() + 100 * calls.size())
	sessions[s] = uid
	return _ok({"session": s, "user": {"id": uid, "username": users[uid].username}, "has_save": saves.has(uid)})


## Gives an existing account a save from another phone.
func seed_save(sub: String, username: String, data: Dictionary) -> String:
	_start_session(sub)
	var uid: String = by_sub[sub]
	users[uid].username = username
	saves[uid] = {"revision": 3, "data": data.duplicate(true)}
	return uid


func _ok(b: Dictionary) -> Dictionary:
	return {"status": 200, "body": b}


func _err(code: int, e: String) -> Dictionary:
	return {"status": code, "body": {"error": e}}

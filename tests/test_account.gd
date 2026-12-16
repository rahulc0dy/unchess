extends Node
## Accounts in the app: Google sign-in flow, one save per account plus the
## guest save, cloud sync. The accounts service is FakeAccountApi (in memory).

const CFG := "user://test_account.cfg"
const GUEST := "user://test_account_guest.json"
const PREFIX := "user://test_account_save_"
const BACKUPS := "user://test_account_backup_"

const FakeApi := preload("res://tests/fake_account_api.gd")

const GAME := {"mode": "uno", "time_control": "blitz_5_0", "outcome": "win", "reason": "checkmate", "opponent_rating": 1200,
	"moves": 30, "duration_ms": 200000, "elo_after": 1216, "created_at": 1800000000, "pgn": "e4"}

var api: FakeApi
var signin: FakeSignIn


class FakeSignIn extends SignInProvider:
	var sub := "g-alice"
	var error := ""
	var signed_out := 0

	func sign_in(_client_id: String, nonce: String) -> Dictionary:
		await Engine.get_main_loop().process_frame
		if error != "":
			return {"ok": false, "error": error}
		return {"ok": true, "kind": "google", "id_token": "%s|%s" % [sub, nonce]}

	func sign_out() -> void:
		signed_out += 1


func _wipe() -> void:
	var dir := DirAccess.open("user://")
	for f in dir.get_files():
		if f.begins_with("test_account"):
			dir.remove(f)


func _setup() -> void:
	_wipe()
	api = FakeApi.new(self)
	signin = FakeSignIn.new()
	Account.api = api
	Account.provider = signin
	Account.cfg_path = CFG
	Account.guest_save = GUEST
	Account.save_prefix = PREFIX
	Account.backup_prefix = BACKUPS
	Account.state = "signed_out"
	Account.uid = ""
	Account.username = ""
	Account.sync = null
	Services.use_save(GUEST)


func _teardown() -> void:
	Account.state = "signed_out"
	Account.uid = ""
	Account.sync = null
	Online.set_account("")
	Services.use_save(GUEST)
	_wipe()


func _guest_progress(coins: int, level: int) -> void:
	var b: LocalBackend = Services.backend
	b.data.user.coins = coins
	b.data.user.level = level
	b.data.games.append(GAME.duplicate())
	b.save()


func _signed_in_new(name := "Rahul_1") -> void:
	await Account.sign_in()
	await Account.choose_username(name)


func _doc(coins: int, level: int) -> Dictionary:
	var d := LocalBackend._defaults()
	d.erase("settings")
	d.user.coins = coins
	d.user.level = level
	d.user.username = "Rahul_1"
	d.games = [GAME.duplicate()]
	return d


func _guest_file_coins() -> int:
	var g := LocalBackend.new(GUEST)
	return int(g.load().user.coins)


func test_first_sign_in_new_account_takes_guest_progress(t) -> void:
	_setup()
	_guest_progress(120, 3)
	t.eq(await Account.sign_in(), "")
	t.eq(Account.state, "needs_username", "a new account picks a username first")
	t.eq(await Account.choose_username("Rahul_1"), "")
	t.eq(Account.state, "signed_in")
	var uid := Account.uid
	t.eq(int(api.saves[uid].data.user.coins), 120, "this phone's progress became the account's")
	t.eq(Services.backend.path, PREFIX + uid + ".json", "the phone now plays from the account's save")
	t.eq(int(Services.backend.profile().user.coins), 120)
	t.eq(str(Services.backend.profile().user.username), "Rahul_1", "the username is the account's")
	t.eq(_guest_file_coins(), 0, "the guest save starts fresh, so the coins can't go into another account")
	t.eq(Online.account_uid, uid, "online games use the account")
	_teardown()


func test_username_errors_pass_through(t) -> void:
	_setup()
	api.seed_save("g-other", "Taken_1", _doc(0, 1))
	await Account.sign_in()
	t.eq(await Account.choose_username("ab"), "invalid_username")
	t.eq(await Account.choose_username("admin"), "reserved_username")
	t.eq(await Account.choose_username("taken_1"), "username_taken", "names are unique ignoring case")
	t.eq(Account.state, "needs_username", "still choosing")
	_teardown()


func test_existing_account_untouched_phone_pulls_silently(t) -> void:
	_setup()
	api.seed_save("g-alice", "Rahul_1", _doc(500, 7))
	t.eq(await Account.sign_in(), "")
	t.eq(Account.state, "signed_in", "a fresh phone just takes the account's progress")
	t.eq(int(Services.backend.profile().user.coins), 500)
	t.eq(int(Services.backend.profile().user.level), 7)
	_teardown()


func test_choose_account_progress_keeps_guest_save(t) -> void:
	_setup()
	api.seed_save("g-alice", "Rahul_1", _doc(500, 7))
	_guest_progress(50, 2)
	t.eq(await Account.sign_in(), "")
	t.eq(Account.state, "choose_progress", "both have progress: the player chooses")
	t.eq(Account.progress_choice(), {"account": {"level": 7, "coins": 500}, "phone": {"level": 2, "coins": 50}})
	t.eq(await Account.resolve_progress(false), "")
	t.eq(Account.state, "signed_in")
	t.eq(int(Services.backend.profile().user.coins), 500, "account progress on this phone")
	t.eq(_guest_file_coins(), 50, "the guest progress stays as it was")
	_teardown()


func test_choose_phone_progress_backs_up_account_copy(t) -> void:
	_setup()
	var uid := api.seed_save("g-alice", "Rahul_1", _doc(500, 7))
	_guest_progress(50, 2)
	await Account.sign_in()
	t.eq(await Account.resolve_progress(true), "")
	t.eq(int(api.saves[uid].data.user.coins), 50, "the account now has this phone's progress")
	t.eq(int(api.saves[uid].revision), 4, "written over the account's latest revision")
	var backups := Array(DirAccess.get_files_at("user://")).filter(func(f): return f.begins_with("test_account_backup_"))
	t.eq(backups.size(), 1, "the replaced account copy is kept on the phone")
	if backups.size() == 1:
		var b: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("user://" + backups[0]))
		t.eq(int(b.user.coins), 500)
	t.eq(_guest_file_coins(), 0, "the guest save moved into the account")
	_teardown()


func test_switching_accounts_never_copies_progress(t) -> void:
	_setup()
	_guest_progress(80, 3)
	await _signed_in_new("Alice_1")
	var a := Account.uid
	await Account.sign_out()
	t.eq(int(Services.backend.profile().user.coins), 0, "signed out: fresh guest progress")
	signin.sub = "g-bob"
	await Account.sign_in()
	await Account.choose_username("Bob_1")
	t.ok(Account.uid != a, "a different account")
	t.eq(int(api.saves[Account.uid].data.user.coins), 0, "Bob did not get Alice's coins")
	t.eq(int(api.saves[a].data.user.coins), 80, "Alice keeps hers")
	_teardown()


func test_sign_out_returns_to_guest_save(t) -> void:
	_setup()
	await _signed_in_new()
	var session := api.session
	await Account.sign_out()
	t.eq(Account.state, "signed_out")
	t.eq(Services.backend.path, GUEST, "back on the guest save")
	t.eq(signin.signed_out, 1, "Google's sheet forgets the choice too")
	t.ok(not api.sessions.has(session), "the session is revoked on the server")
	var cf := ConfigFile.new()
	cf.load(CFG)
	t.eq(str(cf.get_value("account", "session", "")), "", "and forgotten on the phone")
	t.eq(Online.account_uid, "", "online games are guest games again")
	_teardown()


func test_rejected_session_signs_out(t) -> void:
	_setup()
	await _signed_in_new()
	api.sessions.clear()                    # revoked elsewhere, or deleted
	t.eq(await Account.game_ticket(), "")
	t.eq(Account.state, "signed_out", "a rejected session signs the phone out")
	t.eq(Services.backend.path, GUEST)
	_teardown()


func test_delete_account_returns_to_guest_save(t) -> void:
	_setup()
	_guest_progress(80, 3)
	await _signed_in_new()
	var uid := Account.uid
	t.eq(await Account.delete_account(), "")
	t.ok(not api.users.has(uid), "the account is gone on the server")
	t.ok(not FileAccess.file_exists(PREFIX + uid + ".json"), "and its progress on this phone")
	t.eq(Account.state, "signed_out")
	t.eq(Services.backend.path, GUEST)
	_teardown()


func test_settings_never_synced(t) -> void:
	_setup()
	Services.backend.data.settings.dev_unlock_all = true
	_guest_progress(10, 2)
	await _signed_in_new()
	var uid := Account.uid
	t.ok(not (api.saves[uid].data as Dictionary).has("settings"), "device settings stay off the server")
	var remote := _doc(700, 9)
	remote.settings = {"dev_unlock_all": false}
	api.saves[uid] = {"revision": 8, "data": remote}
	Services.backend.data.settings.dev_unlock_all = true
	t.eq(await Account.sync.pull(Services.backend), "")
	t.eq(int(Services.backend.profile().user.coins), 700, "progress came down")
	t.ok(Services.backend.profile().settings.dev_unlock_all, "this phone's settings stayed")
	_teardown()


func test_changes_push_soon(t) -> void:
	_setup()
	await _signed_in_new()
	var uid := Account.uid
	var rev: int = api.saves[uid].revision
	Account.sync.debounce_s = 0.1
	Services.backend.data.user.coins = 33
	Services.backend.save()
	Services.backend.save()
	await get_tree().create_timer(0.4).timeout
	t.eq(int(api.saves[uid].revision), rev + 1, "one push for a burst of changes")
	t.eq(int(api.saves[uid].data.user.coins), 33)
	_teardown()


func test_conflict_adopts_server_copy(t) -> void:
	_setup()
	await _signed_in_new()
	var uid := Account.uid
	api.saves[uid] = {"revision": 10, "data": _doc(999, 9)}
	var told := [false]
	var on_told := func(): told[0] = true
	Account.synced_from_other_device.connect(on_told)
	Services.backend.data.user.coins = 5
	t.eq(await Account.sync.push(Services.backend), "conflict")
	t.eq(int(Services.backend.profile().user.coins), 999, "the other device's progress wins")
	t.ok(told[0], "and the player is told")
	Account.synced_from_other_device.disconnect(on_told)
	_teardown()


func test_pull_rejects_wrong_shape(t) -> void:
	_setup()
	await _signed_in_new()
	var uid := Account.uid
	var before := FileAccess.get_file_as_string(Services.backend.path)
	for bad in [{"user": "not a profile"}, {"games": []}, {"user": {"coins": "lots"}}]:
		api.saves[uid] = {"revision": 20, "data": bad}
		t.eq(await Account.sync.pull(Services.backend), "bad_save", "refused %s" % str(bad))
	t.eq(FileAccess.get_file_as_string(Services.backend.path), before, "the save on the phone is untouched")
	_teardown()


func test_slow_server_is_waiting_not_error(t) -> void:
	_setup()
	t.eq(AccountApi.TIMEOUT_S, 70.0, "a request waits long enough for a sleeping server")
	var states: Array = []
	var on_state := func(s): states.append(s)
	Account.state_changed.connect(on_state)
	api.delay_s = 0.3
	t.eq(await Account.sign_in(), "")
	t.eq(states.slice(0, 2), ["connecting", "needs_username"], "connecting while the server wakes, then on")
	Account.state_changed.disconnect(on_state)
	await Account.sign_out()
	api.delay_s = 0.5
	api.timeout_s = 0.2
	t.eq(await Account.sign_in(), "no_network", "past the timeout it's an error")
	t.eq(Account.state, "signed_out")
	_teardown()


func test_cancelled_sheet_is_silent(t) -> void:
	_setup()
	signin.error = "cancelled"
	t.eq(await Account.sign_in(), "cancelled")
	t.eq(Account.state, "signed_out")
	signin.error = "no_account"
	t.eq(await Account.sign_in(), "no_account")
	signin.error = "something odd"
	t.eq(await Account.sign_in(), "google_error")
	_teardown()


func test_release_build_refuses_http_api(t) -> void:
	var real := AccountApi.new(self)
	real.debug_build = false
	real.base_url = "http://example.com"
	var before := get_child_count()
	var r: Dictionary = await real.request(HTTPClient.METHOD_GET, "/v1/me")
	t.eq(int(r.status), 0, "plain http is refused in release builds")
	t.eq(get_child_count(), before, "no request was made")
	real.base_url = "https://example.com"
	t.ok(AccountApi.url_allowed(real.base_url, false), "https is fine")


func test_username_locked_while_signed_in(t) -> void:
	_setup()
	await _signed_in_new()
	Services.backend.set_username("Someone_else")
	t.eq(str(Services.backend.profile().user.username), "Rahul_1", "the account name can't be edited on the phone")
	_teardown()


func test_launch_uses_account_save_offline(t) -> void:
	_setup()
	_guest_progress(42, 4)
	await _signed_in_new()
	var uid := Account.uid
	Services.use_save(GUEST)               # pretend the app restarted
	Account.state = "signed_out"
	Account.uid = ""
	api.down = true
	await Account.restore()
	t.eq(Account.state, "signed_in", "a stored session signs in without the network")
	t.eq(Account.uid, uid)
	t.eq(Services.backend.path, PREFIX + uid + ".json")
	t.eq(int(Services.backend.profile().user.coins), 42)
	_teardown()


## The accounts service takes at most 64 KB; a long history must still sync.
func test_full_history_fits_the_cloud_limit(t) -> void:
	var b := LocalBackend.new("user://test_account_full.json")
	b.load()
	var pgn := " ".join(PackedStringArray(Array(range(120)).map(func(_i): return "Nxe4+")))
	for i in LocalBackend.MAX_GAMES:
		b.data.games.append({"mode": "uno", "time_control": "blitz_5_0", "outcome": "win", "reason": "checkmate", "opponent_rating": 1200, "moves": 120, "duration_ms": 300000, "elo_after": 1000 + i, "created_at": 1800000000 + i, "pgn": pgn})
	for i in LocalBackend.MAX_TRANSACTIONS:
		b.data.transactions.append({"type": "earn", "amount": i, "currency": "coins", "source": "quest_daily_win_any", "created_at": 1800000000 + i})
	var doc := CloudSync.cloud_doc(b.data)
	t.ok(JSON.stringify(doc).to_utf8_buffer().size() < 60000, "a full save fits (%d bytes)" % JSON.stringify(doc).length())
	t.eq(int((doc.games as Array).back().elo_after), 1000 + LocalBackend.MAX_GAMES - 1, "the newest game is kept")
	t.ok((doc.games as Array).size() >= 10, "enough games for Profile's recent list")
	t.eq(int((doc.transactions as Array).back().amount), LocalBackend.MAX_TRANSACTIONS - 1, "the newest coin record is kept")
	t.eq(b.data.games.size(), LocalBackend.MAX_GAMES, "the phone keeps its full history")
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_account_full.json"))


## Another phone updates the account while this one is choosing: this phone's
## progress must survive, and the choice is shown again with the new numbers.
func test_keep_phone_conflict_never_overwrites_guest(t) -> void:
	_setup()
	var uid := api.seed_save("g-alice", "Rahul_1", _doc(500, 7))
	_guest_progress(50, 2)
	await Account.sign_in()
	api.saves[uid] = {"revision": 9, "data": _doc(900, 8)}
	t.eq(await Account.resolve_progress(true), "conflict")
	t.eq(_guest_file_coins(), 50, "this phone's progress is untouched")
	t.eq(Account.state, "choose_progress", "still choosing")
	t.eq(Account.progress_choice().account.coins, 900, "with the account's new numbers")
	t.eq(await Account.resolve_progress(true), "", "choosing again works")
	t.eq(int(api.saves[uid].data.user.coins), 50)
	_teardown()


## Two phones sign in to a brand-new account at once: the second one's upload
## meets the first one's save and must not overwrite its own guest progress.
func test_new_account_conflict_offers_choice(t) -> void:
	_setup()
	_guest_progress(50, 2)
	await Account.sign_in()
	var uid := Account.uid
	api.saves[uid] = {"revision": 1, "data": _doc(300, 4)}     # the other phone got there first
	t.eq(await Account.choose_username("Rahul_1"), "")
	t.eq(Account.state, "choose_progress", "the player chooses, as when both have progress")
	t.eq(_guest_file_coins(), 50, "this phone's progress is untouched")
	_teardown()


func test_android_provider_unavailable_on_desktop(t) -> void:
	var p := AndroidSignIn.new()
	t.eq(await p.sign_in("client.apps.googleusercontent.com", "n"), {"ok": false, "error": "unavailable"}, "no sheet without the Android plugin")
	p.sign_out()          # harmless without it


func _restart_app() -> void:
	Services.use_save(GUEST)
	Account.state = "signed_out"
	Account.uid = ""
	Account.sync = null


## Played on a plane: the push fails offline. The next launch online must keep
## that progress (and send it), not replace it with the account's older copy.
func test_offline_changes_survive_launch(t) -> void:
	_setup()
	await _signed_in_new()
	var uid := Account.uid
	Account.sync.debounce_s = 0.05
	api.down = true
	Services.backend.data.user.coins = 64
	Services.backend.save()
	await get_tree().create_timer(0.3).timeout
	_restart_app()
	api.down = false
	await Account.restore()
	t.eq(int(Services.backend.profile().user.coins), 64, "the offline progress is kept")
	t.eq(int(api.saves[uid].data.user.coins), 64, "and sent once online")
	_teardown()


## The daily-login claim saves while the launch pull is still out.
func test_change_during_launch_pull_kept(t) -> void:
	_setup()
	await _signed_in_new()
	var uid := Account.uid
	_restart_app()
	api.delay_s = 0.3
	var done := [false]
	(func():
		await Account.restore()
		done[0] = true).call()
	await get_tree().process_frame
	await get_tree().process_frame
	Account.sync.debounce_s = 0.05
	Services.backend.data.user.coins = 12
	Services.backend.save()
	while not done[0]:
		await get_tree().process_frame
	await get_tree().create_timer(0.8).timeout
	t.eq(int(Services.backend.profile().user.coins), 12, "the claim made during the pull is kept")
	t.eq(int(api.saves[uid].data.user.coins), 12, "and reaches the account")
	_teardown()


## Signed out with progress not yet sent (offline); signing back in keeps it.
func test_sign_in_again_keeps_unsent_progress(t) -> void:
	_setup()
	await _signed_in_new()
	var uid := Account.uid
	api.down = true
	Services.backend.data.user.coins = 70
	Services.backend.save()
	await Account.sign_out()
	api.down = false
	t.eq(await Account.sign_in(), "")
	t.eq(Account.state, "signed_in")
	t.eq(int(Services.backend.profile().user.coins), 70, "this phone's unsent progress is kept")
	t.eq(int(api.saves[uid].data.user.coins), 70, "and sent")
	_teardown()


## A push queued for Alice must never land in Bob's account after a quick switch.
func test_late_push_never_crosses_accounts(t) -> void:
	_setup()
	await _signed_in_new("Alice_1")
	var a := Account.uid
	Account.sync.debounce_s = 0.3
	Services.backend.data.user.coins = 33
	Services.backend.save()
	await Account.sign_out()
	signin.sub = "g-bob"
	await Account.sign_in()
	await Account.choose_username("Bob_1")
	var b := Account.uid
	await get_tree().create_timer(0.7).timeout
	t.eq(Account.state, "signed_in", "Bob stays signed in")
	t.eq(Account.uid, b)
	t.eq(int(api.saves[b].data.user.coins), 0, "Alice's progress never reaches Bob's account")
	t.eq(int(Services.backend.profile().user.coins), 0, "nor Bob's phone copy")
	t.eq(int(api.saves[a].data.user.coins), 33, "Alice's change still reached her account")
	_teardown()


## A revoked session can't delete: the account still exists, so never say it was deleted.
func test_delete_with_revoked_session_is_not_done(t) -> void:
	_setup()
	await _signed_in_new()
	var uid := Account.uid
	api.sessions.clear()
	t.eq(await Account.delete_account(), "no_session")
	t.ok(api.users.has(uid), "the account still exists")
	t.eq(Account.state, "signed_out", "signed out: sign in again to delete")
	_teardown()


## Long games: the cloud copy must still fit the service's 64 KB limit.
func test_long_games_still_fit_the_cloud_limit(t) -> void:
	var b := LocalBackend.new("user://test_account_long.json")
	b.load()
	var pgn := " ".join(PackedStringArray(Array(range(600)).map(func(_i): return "Nxe4+")))
	for i in LocalBackend.MAX_GAMES:
		var g: Dictionary = GAME.duplicate()
		g.pgn = pgn
		g.created_at = 1800000000 + i
		b.data.games.append(g)
	var doc := CloudSync.cloud_doc(b.data)
	var size := JSON.stringify(doc).to_utf8_buffer().size()
	t.ok(size < 60000, "fits (%d bytes)" % size)
	t.eq(str((doc.games as Array).back().pgn), pgn, "the newest game keeps its moves")
	t.eq(int((doc.games as Array).back().created_at), 1800000000 + LocalBackend.MAX_GAMES - 1)
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_account_long.json"))

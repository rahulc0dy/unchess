class_name DevSignIn
extends SignInProvider
## Desktop debug builds: sign in to a local accounts service started with
## DEV_LOGIN=1 under a typed name. Release builds never offer it.

var name := ""


func _init(p_name := "") -> void:
	name = p_name


func sign_in(_web_client_id: String, _nonce: String) -> Dictionary:
	if not OS.is_debug_build() or name.strip_edges() == "":
		return {"ok": false, "error": "unavailable"}
	return {"ok": true, "kind": "dev", "name": name.strip_edges()}

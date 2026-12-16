class_name SignInProvider
extends RefCounted
## Gets proof of who the player is. sign_in resolves to one of
##   {ok: true, kind: "google", id_token}   (Android's Google sheet)
##   {ok: true, kind: "dev", name}          (desktop debug builds)
##   {ok: false, error: "cancelled" | "no_account" | "unavailable" | "error"}
## This base class is used where no sign-in exists (e.g. release desktop).


func sign_in(_web_client_id: String, _nonce: String) -> Dictionary:
	return {"ok": false, "error": "unavailable"}


func sign_out() -> void:
	pass

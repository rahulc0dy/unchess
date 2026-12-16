class_name AndroidSignIn
extends SignInProvider
## Android's own Google account sheet, through the UncastleSignIn plugin
## (android_plugin/uncastle_signin): signIn(web_client_id, nonce) answers with
## the signal sign_in_finished(ok, value), value being the ID token or an error.

const SINGLETON := "UncastleSignIn"


func _plugin() -> Object:
	return Engine.get_singleton(SINGLETON) if Engine.has_singleton(SINGLETON) else null


func sign_in(web_client_id: String, nonce: String) -> Dictionary:
	var p := _plugin()
	if p == null or web_client_id == "":
		return {"ok": false, "error": "unavailable"}
	p.call("signIn", web_client_id, nonce)
	var res: Array = await p.sign_in_finished
	var ok := bool(res[0])
	var value := str(res[1])
	if ok and value != "":
		return {"ok": true, "kind": "google", "id_token": value}
	return {"ok": false, "error": value if value in ["cancelled", "no_account"] else "error"}


func sign_out() -> void:
	var p := _plugin()
	if p:
		p.call("signOut")

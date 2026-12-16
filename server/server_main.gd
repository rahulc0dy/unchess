extends Node
## Dedicated game server. Run from the project:
##   godot --headless --path . --scene res://server/server_main.tscn
## or run the "Linux Server" export. Settings come from the environment:
##   PORT       port to listen on (default 8787)
##   BIND       address to bind (default * = all)
##   PROXIED=1  behind a reverse proxy (Render, Caddy): per-address limits off
##   TLS_CERT, TLS_KEY  PEM files: serve wss:// directly (e.g. Let's Encrypt)

const DEFAULT_PORT := 8787

var server := MatchServer.new()
var _next_report := 0


func _ready() -> void:
	Engine.max_fps = 30          # a server has no screen: don't spin the CPU
	var port_env := OS.get_environment("PORT")
	var port := int(port_env) if port_env.is_valid_int() else DEFAULT_PORT
	var bind := OS.get_environment("BIND")
	server.proxied = OS.get_environment("PROXIED") == "1"
	var tls: TLSOptions = null
	var cert_path := OS.get_environment("TLS_CERT")
	var key_path := OS.get_environment("TLS_KEY")
	if cert_path != "" and key_path != "":
		var cert := X509Certificate.new()
		var key := CryptoKey.new()
		if cert.load(cert_path) != OK or key.load(key_path) != OK:
			printerr("Could not read TLS_CERT / TLS_KEY")
			get_tree().quit(1)
			return
		tls = TLSOptions.server(key, cert)
	var err := server.listen(port, bind if bind != "" else "*", tls)
	if err != OK:
		printerr("Could not listen on port %d (error %d)" % [port, err])
		get_tree().quit(1)
		return
	server.log_line.connect(_log)
	_log("listening on port %d (%s%s)" % [port, "wss" if tls else "ws", ", behind a proxy" if server.proxied else ""])


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	server.poll(now)
	if now >= _next_report:
		_next_report = now + 10 * 60 * 1000
		_log("%d connections, %d rooms" % [server.peer_count(), server.room_count()])


func _log(text: String) -> void:
	print("%s %s" % [Time.get_datetime_string_from_system(true), text])


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		server.stop()
